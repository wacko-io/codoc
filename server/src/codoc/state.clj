(ns codoc.state
  (:import [java.time Instant]))

(defn create-store []
  {:blocks (ref [{:id 1 :kind "heading" :text "Новый документ"}
                 {:id 2 :kind "paragraph" :text "Начните редактировать или напишите @bot в чат."}])
   :history (ref [])
   :version (ref 1)
   :messages (ref [])
   :next-msg-id (ref 1)
   :clients (ref {})
   :next-guest-id (ref 1)})

(defn reindex-blocks [blocks]
  (mapv (fn [id block] (assoc block :id id)) (iterate inc 1) blocks))

(defn- valid-index? [blocks index]
  (and (integer? index) (<= 1 index (count blocks))))

(defn- missing-block [index]
  {:error (str "Блок #" index " не существует")})

(defn- splice-blocks [blocks start end replacement]
  (into (into (subvec blocks 0 start) replacement) (subvec blocks end)))

(defn add-block [blocks kind text]
  (reindex-blocks (conj blocks {:kind kind :text text})))

(defn insert-after [blocks index kind text]
  (if (and (integer? index) (<= 0 index (count blocks)))
    (reindex-blocks (splice-blocks blocks index index [{:kind kind :text text}]))
    (missing-block index)))

(defn update-block [blocks index text]
  (if (valid-index? blocks index)
    (reindex-blocks (assoc-in blocks [(dec index) :text] text))
    (missing-block index)))

(defn set-kind [blocks index kind]
  (if (valid-index? blocks index)
    (reindex-blocks (assoc-in blocks [(dec index) :kind] kind))
    (missing-block index)))

(defn split-block [blocks index pos]
  (if (valid-index? blocks index)
    (let [text (:text (nth blocks (dec index)))]
      (if (and (integer? pos) (<= 1 pos) (< pos (count text)))
        (reindex-blocks
         (splice-blocks blocks (dec index) index
                        [{:kind "paragraph" :text (subs text 0 pos)}
                         {:kind "paragraph" :text (subs text pos)}]))
        {:error (str "Нельзя разбить блок #" index " на позиции " pos)}))
    (missing-block index)))

(defn move-block [blocks from to]
  (cond
    (not (valid-index? blocks from)) (missing-block from)
    (not (valid-index? blocks to)) (missing-block to)
    :else
    (let [block (nth blocks (dec from))
          remaining (splice-blocks blocks (dec from) from [])]
      (reindex-blocks (splice-blocks remaining (dec to) (dec to) [block])))))

(defn delete-block [blocks index]
  (if (valid-index? blocks index)
    (reindex-blocks (splice-blocks blocks (dec index) index []))
    (missing-block index)))

(defn apply-doc-op!
  "Applies a pure block operation. Returns the resulting blocks and version, or an error."
  [{:keys [blocks history version]} op & args]
  (dosync
   (let [previous @blocks
         result (apply op previous args)]
     (if (:error result)
       result
       (do
         (alter history #(vec (take-last 20 (conj % previous))))
         (ref-set blocks result)
         {:blocks result :version (alter version inc)})))))

(defn undo-doc! [{:keys [blocks history version]}]
  (dosync
   (if-let [previous (peek @history)]
     (do
       (alter history pop)
       (ref-set blocks previous)
       {:blocks previous :version (alter version inc)})
     {:error "Нет изменений для отмены"})))

(defn add-chat-message! [{:keys [messages next-msg-id]} user role text]
  (let [timestamp (str (Instant/now))]
    (dosync
     (let [message {:id @next-msg-id :user user :role role :text text :ts timestamp}]
       (alter next-msg-id inc)
       (alter messages conj message)
       message))))

(defn register-client! [{:keys [clients next-guest-id]} channel]
  (dosync
   (if-let [client (get @clients channel)]
     client
     (let [client {:name (str "Гость-" @next-guest-id) :role "human"}]
       (alter next-guest-id inc)
       (alter clients assoc channel client)
       client))))

(defn update-client! [{:keys [clients]} channel name role]
  (dosync
   (when (contains? @clients channel)
     (let [client {:name name :role role}]
       (alter clients assoc channel client)
       client))))

(defn unregister-client! [{:keys [clients]} channel]
  (dosync
   (alter clients dissoc channel)))

(defn snapshot [{:keys [blocks version messages clients]}]
  (dosync
   {:blocks @blocks
    :version @version
    :messages @messages
    :users (vec (vals @clients))}))
