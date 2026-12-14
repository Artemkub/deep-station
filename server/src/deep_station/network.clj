(ns deep-station.network
  "TCP-сервер: подключения игроков по telnet и бота.

  - Отдельный поток на каждого клиента, построчный протокол в UTF-8.
  - Служебные последовательности telnet (IAC) вырезаются из байтов до
    декодирования, поэтому не попадают в разбор команд.
  - Реестр соединений хранится в ref. Запись в сокет идёт через agent
    соединения: строки в один сокет не перемешиваются, а отправка,
    вызванная внутри транзакции, выполняется только после её коммита."
  (:require [clojure.string :as str]
            [deep-station.protocol :as protocol]
            [deep-station.station :as station]
            [deep-station.world :as world])
  (:import (java.io ByteArrayOutputStream IOException InputStream OutputStream)
           (java.net ServerSocket Socket SocketException)
           (java.nio.charset StandardCharsets)))

(def max-line-bytes
  "Строки длиннее отбрасываются с ошибкой."
  512)

;; Чтение строк

(def ^:private IAC 255)
(def ^:private SB 250)
(def ^:private SE 240)

(defn- decode [^ByteArrayOutputStream buf]
  (String. (.toByteArray buf) StandardCharsets/UTF_8))

(defn read-line!
  "Читает одну строку из `in`, вырезая команды telnet:
  IAC + команда, IAC + WILL/WONT/DO/DONT + опция, подсогласование IAC SB … IAC SE.
  Возвращает `{:line строка}`, `{:too-long true}` или `:eof`."
  [^InputStream in max-bytes]
  (let [buf (ByteArrayOutputStream.)]
    (loop [state :data, overflow? false, seen? false]
      (let [b (.read in)]
        (if (neg? b)
          (cond overflow? {:too-long true}
                seen?     {:line (decode buf)}
                :else     :eof)
          (case state
            :data   (cond
                      (= b IAC)  (recur :iac overflow? true)
                      (= b 10)   (if overflow? {:too-long true} {:line (decode buf)})
                      (= b 13)   (recur :data overflow? true)
                      (>= (.size buf) max-bytes) (recur :data true true)
                      :else      (do (.write buf b) (recur :data overflow? true)))
            :iac    (cond
                      (= b IAC)      (do (when-not overflow? (.write buf b))
                                         (recur :data overflow? true))
                      (<= 251 b 254) (recur :option overflow? true)
                      (= b SB)       (recur :sb overflow? true)
                      :else          (recur :data overflow? true))
            :option (recur :data overflow? true)
            :sb     (recur (if (= b IAC) :sb-iac :sb) overflow? true)
            :sb-iac (recur (if (= b SE) :data :sb) overflow? true)))))))

(defn clean-line
  "Строка не в UTF-8 — `{:error :bad-encoding}`, иначе `{:text строка}` без
  управляющих символов и крайних пробелов."
  [s]
  (if (str/includes? s "\uFFFD")
    {:error :bad-encoding}
    {:text (str/trim (str/replace s #"\p{Cntrl}" ""))}))

(defn valid-name?
  "Имя игрока: от 1 до 32 букв, цифр, дефисов или подчёркиваний."
  [s]
  (boolean (re-matches #"[\p{L}\p{N}_-]{1,32}" s)))

;; Соединения

(defn- write-line [^OutputStream out line]
  (try
    (.write out (.getBytes (str line protocol/line-end) StandardCharsets/UTF_8))
    (.flush out)
    (catch IOException _))
  out)

(defn send-line!
  "Отправляет строку протокола клиенту. Можно вызывать и внутри транзакции:
  agent выполнит отправку только после коммита."
  [conn line]
  (send-off (:out conn) write-line line)
  nil)

(defn connections
  "Все текущие соединения."
  [server]
  (vals (:conns @(:registry server))))

(defn players-online
  "Соединения, прошедшие вход."
  [server]
  (filter :player (connections server)))

(defn broadcast!
  "Отправляет строку всем вошедшим игрокам, кроме соединения `except`."
  [server line & {:keys [except]}]
  (doseq [conn (players-online server)
          :when (not= except (:id conn))]
    (send-line! conn line)))

(defn send-to-player!
  "Отправляет строку только игроку `player` (если он в сети)."
  [server player line]
  (doseq [conn (players-online server)
          :when (= player (:player conn))]
    (send-line! conn line)))

(defn- register! [server ^Socket socket]
  (dosync
   (let [id   (:next-id @(:registry server))
         conn {:id id :socket socket :out (agent (.getOutputStream socket)) :player nil}]
     (alter (:registry server) #(-> % (update :next-id inc) (assoc-in [:conns id] conn)))
     conn)))

(defn- set-player! [server conn player]
  (dosync
   (get-in (alter (:registry server) assoc-in [:conns (:id conn) :player] player)
           [:conns (:id conn)])))

(defn- room-description [server id]
  (station/room-by-id (get-in server [:world :config]) id))

(defn- login!
  "Вход по имени. Возвращает соединение — с игроком, если вход удался."
  [server conn player]
  (if-not (valid-name? player)
    (do (send-line! conn (protocol/invalid-name-error)) conn)
    (let [{:keys [ok resumed?]} (world/join! (:world server) player (:start-room server))]
      (if ok
        (let [conn (set-player! server conn player)]
          (send-line! conn (protocol/logged-in player (room-description server (:room ok)) resumed?))
          ((:publish server) server [(protocol/player-joined player)] (:id conn))
          conn)
        (do (send-line! conn (protocol/name-taken-error player)) conn)))))

(defn- drop-client!
  "Закрывает соединение: игрок отключается, остальные получают событие."
  [server {:keys [id]}]
  (let [conn (dosync
              (let [conn (get-in @(:registry server) [:conns id])]
                (alter (:registry server) update :conns dissoc id)
                conn))]
    (when-let [player (:player conn)]
      (world/disconnect! (:world server) player)
      ((:publish server) server [(protocol/player-left player)] nil))
    (await-for 1000 (:out conn))
    (.close ^Socket (:socket conn))))

(defn- run-command [server conn text]
  (try
    ((:on-command server) server conn text)
    (catch Exception e
      (binding [*out* *err*]
        (println "Ошибка обработки команды" (pr-str text) ":" (.getMessage e)))
      (send-line! conn (protocol/error "внутренняя ошибка сервера.")))))

(defn- handle-client [server ^Socket socket]
  (let [conn (register! server socket)
        in   (.getInputStream socket)]
    (try
      (send-line! conn (protocol/welcome))
      (loop [conn conn]
        (let [result (read-line! in max-line-bytes)]
          (cond
            (= :eof result)    nil
            (:too-long result) (do (send-line! conn (protocol/line-too-long-error))
                                   (recur conn))
            :else
            (let [{:keys [text error]} (clean-line (:line result))]
              (cond
                error                (do (send-line! conn (protocol/bad-encoding-error))
                                         (recur conn))
                (str/blank? text)    (recur conn)
                (= "выход" (str/lower-case text)) (send-line! conn (protocol/goodbye))
                (nil? (:player conn)) (recur (login! server conn text))
                :else                (do (run-command server conn text)
                                         (recur conn)))))))
      (catch IOException _)
      (finally
        (drop-client! server conn)))))

;; Сервер

(defn- start-thread! [name daemon? f]
  (doto (Thread. ^Runnable f ^String name)
    (.setDaemon daemon?)
    (.start)))

(defn- accept-loop [server]
  (let [^ServerSocket ss (:socket server)]
    (loop []
      (when-let [socket (try (.accept ss) (catch SocketException _ nil))]
        (.setTcpNoDelay ^Socket socket true)
        (start-thread! "abyss-client" true #(handle-client server socket))
        (recur)))))

(defn- unknown-command [_server conn _text]
  (send-line! conn (protocol/unknown-command-error)))

(defn- broadcast-lines [server lines except]
  (doseq [line lines]
    (broadcast! server line :except except)))

(defn start-server!
  "Запускает TCP-сервер для мира `world`.
  Опции: `:port` (5555, 0 — любой свободный), `:start-room` (:control),
  `:on-command` — `(f server conn текст)` для команд вошедшего игрока,
  `:publish` — `(f server строки id-соединения-или-nil)` для событий о входе и
  выходе игроков; по умолчанию — прямая рассылка."
  [world {:keys [port start-room on-command publish]
          :or   {port 5555 start-room :control on-command unknown-command
                 publish broadcast-lines}}]
  (let [server {:world      world
                :socket     (ServerSocket. port)
                :registry   (ref {:next-id 1 :conns {}})
                :start-room start-room
                :on-command on-command
                :publish    publish}]
    (start-thread! "abyss-accept" false #(accept-loop server))
    server))

(defn port
  "Порт, на котором слушает сервер."
  [server]
  (.getLocalPort ^ServerSocket (:socket server)))

(defn stop-server!
  "Перестаёт принимать подключения и закрывает все соединения."
  [server]
  (.close ^ServerSocket (:socket server))
  (doseq [conn (connections server)]
    (.close ^Socket (:socket conn)))
  nil)
