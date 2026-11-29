(ns codoc.protocol
  (:require [clojure.data.json :as json]
            [clojure.string :as str]))

(defn decode-message [raw-str]
  (if (str/starts-with? raw-str "{")
    (json/read-str (str/trimr raw-str)
                   :key-fn keyword
                   :extra-data-fn json/on-extra-throw)
    {:type "idiom" :text raw-str}))

(defn encode-message [data]
  (json/write-str data))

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

(defn chat-event-msg [message]
  {:type "chat_event" :message message})

(defn bot-status-msg [status detail]
  {:type "bot_status_event" :status status :detail detail})

(defn error-msg [message]
  {:type "error" :message message})
