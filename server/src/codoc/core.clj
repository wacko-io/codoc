(ns codoc.core
  (:require [clojure.string :as str]
            [codoc.idioms :as idioms]
            [codoc.protocol :as protocol]
            [codoc.state :as state]
            [org.httpkit.server :as http]))

(defn- send-message! [channel message]
  (http/send! channel (protocol/encode-message message)))

(defn- broadcast! [store message]
  (let [encoded (protocol/encode-message message)]
    (doseq [channel (keys @(:clients store))]
      (http/send! channel encoded))))

(defn- state-message [store snapshot]
  (protocol/state-sync-msg (assoc snapshot :last-change @(:last-change store))))

(defn- broadcast-state! [store]
  (broadcast! store (state-message store (state/snapshot store))))

(defn- handle-join! [store channel {:keys [user role]}]
  (if (and (string? user) (not (str/blank? user)) (#{"human" "bot"} role))
    (when (state/update-client! store channel user role)
      (broadcast-state! store))
    (send-message! channel (protocol/error-msg "Для входа нужны имя и роль human или bot"))))

(defn- handle-idiom! [store channel {:keys [name role]} text]
  (let [{:keys [kind snapshot message]}
        (dosync
         (let [{:keys [kind last-change] :as result}
               (idioms/execute-idiom! store name role text)]
           (when (= :sync kind)
             (ref-set (:last-change store) last-change))
           result))]
    (case kind
      :sync (broadcast! store (state-message store snapshot))
      :show (send-message! channel (state-message store snapshot))
      :chat (broadcast! store (protocol/chat-event-msg message))
      :error (send-message! channel (protocol/error-msg message)))))

(defn- handle-bot-status! [store channel client {:keys [status detail]}]
  (cond
    (not= "bot" (:role client))
    (send-message! channel (protocol/error-msg "Статус может отправлять только бот"))

    (not (and (#{"thinking" "editing" "idle"} status) (string? detail)))
    (send-message! channel (protocol/error-msg "Некорректный статус бота"))

    :else
    (broadcast! store (protocol/bot-status-msg status detail))))

(defn- handle-message! [store channel client raw]
  (if-not (string? raw)
    (send-message! channel (protocol/error-msg "Ожидается текстовое сообщение"))
    (let [message (try
                    (protocol/decode-message raw)
                    (catch Exception _ nil))]
      (case (:type message)
        "join" (handle-join! store channel message)
        "idiom" (handle-idiom! store channel client (:text message))
        "bot_status" (handle-bot-status! store channel client message)
        (send-message! channel
                       (protocol/error-msg (if message
                                             "Неизвестный тип сообщения"
                                             "Некорректное сообщение JSON")))))))

(defn- receive! [store channel raw]
  (locking store
    (when-let [client (get @(:clients store) channel)]
      (handle-message! store channel client raw))))

(defn- close! [store channel _status]
  (locking store
    (when (contains? @(:clients store) channel)
      (state/unregister-client! store channel)
      (broadcast-state! store))))

(defn- handle-request [store {:keys [uri websocket?] :as request}]
  (cond
    (not= "/ws" uri)
    {:status 404 :body "Use WebSocket /ws"}

    (not websocket?)
    {:status 426 :headers {"Upgrade" "websocket"} :body "Use WebSocket /ws"}

    :else
    ;; Serialize callbacks so broadcasts follow the order of state changes.
    (locking store
      (http/as-channel request
                       {:on-open (fn [channel]
                                   (when (http/open? channel)
                                     (state/register-client! store channel)
                                     (broadcast-state! store)))
                        :on-receive (partial receive! store)
                        :on-close (partial close! store)}))))

(defn -main [& _args]
  (let [port (parse-long (or (System/getenv "PORT") "8080"))]
    (when-not (and port (<= 0 port 65535))
      (throw (ex-info "PORT должен быть целым числом от 0 до 65535" {})))
    (let [store (assoc (state/create-store) :last-change (ref nil))
          server (http/run-server (partial handle-request store)
                                  {:port port :legacy-return-value? false})]
      (.addShutdownHook (Runtime/getRuntime)
                        (Thread. (fn []
                                   (when-let [stopped (http/server-stop! server)]
                                     (deref stopped 2000 nil)))))
      (println (str "CoDoc слушает ws://localhost:" (http/server-port server) "/ws")))))
