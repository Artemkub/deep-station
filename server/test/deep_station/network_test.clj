(ns deep-station.network-test
  (:require [clojure.test :refer [deftest is testing use-fixtures]]
            [deep-station.network :as net]
            [deep-station.protocol :as protocol]
            [deep-station.station :as station]
            [deep-station.world :as world])
  (:import (java.io BufferedReader ByteArrayInputStream InputStreamReader)
           (java.net Socket)
           (java.nio.charset StandardCharsets)))

;; Чтение строк

(defn- bytes-in [& parts]
  (ByteArrayInputStream.
   (byte-array (mapcat #(if (string? %) (.getBytes ^String % StandardCharsets/UTF_8) (map unchecked-byte %))
                       parts))))

(deftest read-line-test
  (testing "обычная строка, \\r\\n и \\n"
    (let [in (bytes-in "осмотри станцию\r\nпомощь\n")]
      (is (= {:line "осмотри станцию"} (net/read-line! in 512)))
      (is (= {:line "помощь"} (net/read-line! in 512)))
      (is (= :eof (net/read-line! in 512)))))
  (testing "команды telnet вырезаются"
    (is (= {:line "привет"}
           (net/read-line! (bytes-in [255 251 1] "при" [255 253 3] "вет" [255 241] "\r\n") 512))))
  (testing "подсогласование IAC SB … IAC SE вырезается целиком"
    (is (= {:line "карта"}
           (net/read-line! (bytes-in [255 250 24 0] "xterm" [255 240] "карта\n") 512))))
  (testing "слишком длинная строка отбрасывается целиком, следующая читается"
    (let [in (bytes-in (apply str (repeat 600 "a")) "\nок\n")]
      (is (= {:too-long true} (net/read-line! in 512)))
      (is (= {:line "ок"} (net/read-line! in 512)))))
  (testing "последняя строка без перевода строки"
    (let [in (bytes-in "выход")]
      (is (= {:line "выход"} (net/read-line! in 512)))
      (is (= :eof (net/read-line! in 512))))))

(deftest clean-line-test
  (is (= {:text "статус"} (net/clean-line "  ст\u0007атус\t ")))
  (is (= {:error :bad-encoding} (net/clean-line "abc\uFFFD"))))

(deftest valid-name-test
  (is (net/valid-name? "Иван"))
  (is (net/valid-name? "ABYSS-ROBOT"))
  (is (net/valid-name? "игрок_2"))
  (is (not (net/valid-name? "")))
  (is (not (net/valid-name? "два слова")))
  (is (not (net/valid-name? (apply str (repeat 33 "я"))))))

;; Подключения

(defn- echo-command [_server conn text]
  (net/send-line! conn (protocol/answer (str "принято: " text))))

(defn- start []
  (net/start-server! (world/create-world (station/load-config))
                     {:port 0 :on-command echo-command}))

(defn- connect [server]
  (let [socket (doto (Socket. "localhost" (int (net/port server))) (.setSoTimeout 3000))]
    {:socket socket
     :in     (BufferedReader. (InputStreamReader. (.getInputStream socket) StandardCharsets/UTF_8))
     :out    (.getOutputStream socket)}))

(defn- send-raw [client ^bytes data]
  (doto (:out client) (.write data) (.flush)))

(defn- send-ln [client text]
  (send-raw client (.getBytes (str text "\r\n") StandardCharsets/UTF_8)))

(defn- read-ln [client]
  (.readLine ^BufferedReader (:in client)))

(defn- close [client]
  (.close ^Socket (:socket client)))

(defn- login [server player]
  (let [client (connect server)]
    (read-ln client)
    (send-ln client player)
    (read-ln client)
    client))

(def ^:dynamic *server* nil)

(use-fixtures :each
  (fn [test]
    (binding [*server* (start)]
      (try (test) (finally (net/stop-server! *server*))))))

(deftest login-test
  ;; Оба клиента живут до конца теста и закрываются явно: на JDK 13+ сокет,
  ;; на который нет ссылок, закрывает сборщик мусора, и сервер разослал бы
  ;; «отключился» посреди теста.
  (let [server *server*
        ivan   (connect server)
        other  (connect server)]
    (try
      (is (= "ОТВЕТ: станция ABYSS-9 на связи. Введите имя." (read-ln ivan)))
      (send-ln ivan "два слова")
      (is (= (protocol/invalid-name-error) (read-ln ivan)))
      (send-ln ivan "Иван")
      (is (= "ОТВЕТ: вы вошли как Иван. Вы в центре управления." (read-ln ivan)))
      (testing "другие видят подключение, занятое имя не даётся"
        (read-ln other)
        (send-ln other "Иван")
        (is (= "ОШИБКА: имя Иван уже занято." (read-ln other)))
        (send-ln other "Пётр")
        (is (= "ОТВЕТ: вы вошли как Пётр. Вы в центре управления." (read-ln other)))
        (is (= "СОБЫТИЕ: Пётр подключился." (read-ln ivan))))
      (testing "команды вошедшего игрока уходят в обработчик"
        (send-ln ivan "осмотри станцию")
        (is (= "ОТВЕТ: принято: осмотри станцию" (read-ln ivan))))
      (finally
        (close ivan)
        (close other)))))

(deftest disconnect-and-resume-test
  (let [server *server*]
    (let [ivan (login server "Иван")
          petr (login server "Пётр")]
      (read-ln ivan)                                     ; Пётр подключился
      (dosync (alter (:players (:world server)) assoc-in ["Пётр" :room] :laboratory))
      (testing "обрыв одного клиента не мешает остальным"
        (close petr)
        (is (= "СОБЫТИЕ: Пётр отключился." (read-ln ivan)))
        (send-ln ivan "статус")
        (is (= "ОТВЕТ: принято: статус" (read-ln ivan)))
        (is (= ["Иван"] (map :player (net/players-online server))))
        (is (false? (get-in (world/snapshot (:world server)) [:players "Пётр" :online?])))))
    (testing "повторный вход под тем же именем — туда, где был"
      (let [again (connect server)]
        (read-ln again)
        (send-ln again "Пётр")
        (is (= "ОТВЕТ: с возвращением, Пётр. Вы в лаборатории." (read-ln again)))))))

(deftest protocol-errors-test
  (let [server *server*
        ivan   (login server "Иван")]
    (testing "слишком длинная строка — ошибка, соединение живо"
      (send-ln ivan (apply str (repeat 1000 "я")))
      (is (= "ОШИБКА: слишком длинная строка." (read-ln ivan)))
      (send-ln ivan "помощь")
      (is (= "ОТВЕТ: принято: помощь" (read-ln ivan))))
    (testing "строка не в UTF-8 (cp1251 из Windows telnet) — ошибка"
      (send-raw ivan (byte-array (map unchecked-byte [0xEF 0xF0 0xE8 13 10])))
      (is (= "ОШИБКА: строка не в кодировке UTF-8." (read-ln ivan))))
    (testing "команды telnet и пустые строки не доходят до обработчика"
      (send-raw ivan (byte-array (map unchecked-byte [255 251 1 13 10])))
      (send-ln ivan "")
      (send-ln ivan "карта")
      (is (= "ОТВЕТ: принято: карта" (read-ln ivan))))))

(deftest goodbye-test
  (let [server *server*
        ivan   (login server "Иван")]
    (send-ln ivan "выход")
    (is (= "ОТВЕТ: связь завершена." (read-ln ivan)))
    (is (nil? (read-ln ivan)) "сервер закрыл соединение")))

(deftest many-clients-test
  (let [server  *server*
        clients (doall (for [i (range 10)] (login server (str "игрок" i))))]
    (is (instance? clojure.lang.Ref (:registry server)))
    (is (= 10 (count (net/players-online server))))
    (testing "все клиенты одновременно шлют команды и получают свои ответы"
      (let [answers (doall (pmap (fn [[i c]]
                                   ;; события о подключении последующих игроков пропускаем
                                   (send-ln c (str "команда " i))
                                   (some #(when (.startsWith ^String % "ОТВЕТ") %)
                                         (repeatedly 20 #(read-ln c))))
                                 (map-indexed vector clients)))]
        (is (= (map #(str "ОТВЕТ: принято: команда " %) (range 10)) answers))))))
