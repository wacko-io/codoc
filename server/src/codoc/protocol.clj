;; кодирование и декодирование ws-сообщений между клиентами, ботом и сервером
(ns codoc.protocol
  (:require [clojure.data.json :as json]
            [clojure.string :as str]))

;; json парсим по ведущей скобке, а голый текст сразу считаем идиомой (удобно для websocat)
(defn decode-message [raw-str]
  (if (str/starts-with? raw-str "{")
    (json/read-str (str/trimr raw-str)
                   :key-fn keyword
                   :extra-data-fn json/on-extra-throw)
    {:type "idiom" :text raw-str}))

;; сериализация исходящего события в json
(defn encode-message [data]
  (json/write-str data))

;; конструкторы исходящих ws-сообщений по контракту protocol.md
(defn state-sync-msg [{:keys [version blocks users messages last-change]}]
  {:type "state_sync"
   :version version
   :blocks blocks
   :users users
   :messages messages
   :last_change (when last-change
                  {:user (:user last-change)
                   :idiom (:idiom last-change)
                   :affected_indices (:affected-indices last-change)})})

;; событие нового сообщения в общем чате
(defn chat-event-msg [message]
  {:type "chat_event" :message message})

;; событие смены статуса бота (thinking / editing / idle)
(defn bot-status-msg [status detail]
  {:type "bot_status_event" :status status :detail detail})

;; ошибка выполнения команды (отправляется только автору)
(defn error-msg [message]
  {:type "error" :message message})
