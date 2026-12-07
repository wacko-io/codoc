;; хранилище состояния сервера на stm (ref/dosync) и чистые функции редактирования блоков
(ns codoc.state
  (:import [java.time Instant]))

;; все разделяемые данные в stm ref (не atom), чтобы обновлять blocks/history/version одной транзакцией
(defn create-store []
  {:blocks (ref [{:id 1 :kind "heading" :text "Новый документ"}
                 {:id 2 :kind "paragraph" :text "Начните редактировать или напишите @bot в чат."}])
   :history (ref [])
   :version (ref 1)
   :last-change (ref nil)
   :messages (ref [])
   :next-msg-id (ref 1)
   :clients (ref {})
   :next-guest-id (ref 1)})

;; перенумеровываем блоки с 1 после любой мутации
(defn reindex-blocks [blocks]
  (mapv (fn [id block] (assoc block :id id)) (iterate inc 1) blocks))

;; проверка границ 1-based индекса блока
(defn- valid-index? [blocks index]
  (and (integer? index) (<= 1 index (count blocks))))

;; единый формат ошибки при обращении к несуществующему блоку
(defn- missing-block [index]
  {:error (str "Блок #" index " не существует")})

;; вырезает диапазон [start, end) и подставляет replacement в новый вектор
(defn- splice-blocks [blocks start end replacement]
  (into (into (subvec blocks 0 start) replacement) (subvec blocks end)))

;; чистые функции переходов документа (принимают вектор, возвращают новый)
(defn add-block [blocks kind text]
  (reindex-blocks (conj blocks {:kind kind :text text})))

;; вставка после индекса (0 - в начало документа)
(defn insert-after [blocks index kind text]
  (if (and (integer? index) (<= 0 index (count blocks)))
    (reindex-blocks (splice-blocks blocks index index [{:kind kind :text text}]))
    (missing-block index)))

;; замена текста существующего блока
(defn update-block [blocks index text]
  (if (valid-index? blocks index)
    (reindex-blocks (assoc-in blocks [(dec index) :text] text))
    (missing-block index)))

;; переключение типа блока heading/paragraph
(defn set-kind [blocks index kind]
  (if (valid-index? blocks index)
    (reindex-blocks (assoc-in blocks [(dec index) :kind] kind))
    (missing-block index)))

;; делит блок на два абзаца по utf-16 позиции (совпадает с selectionStart в js)
(defn split-block [blocks index pos]
  (if (valid-index? blocks index)
    (let [text (:text (nth blocks (dec index)))
          last-position (dec (count text))]
      (cond
        (< last-position 1)
        {:error (str "Блок #" index " слишком короткий для разбиения")}

        (and (integer? pos) (<= 1 pos last-position))
        (reindex-blocks
         (splice-blocks blocks (dec index) index
                        [{:kind "paragraph" :text (subs text 0 pos)}
                         {:kind "paragraph" :text (subs text pos)}]))

        :else
        {:error (str "Для разбиения блока #" index " укажите позицию от 1 до " last-position)}))
    (missing-block index)))

;; перенос блока с позиции from на позицию to
(defn move-block [blocks from to]
  (cond
    (not (valid-index? blocks from)) (missing-block from)
    (not (valid-index? blocks to)) (missing-block to)
    :else
    (let [block (nth blocks (dec from))
          remaining (splice-blocks blocks (dec from) from [])]
      (reindex-blocks (splice-blocks remaining (dec to) (dec to) [block])))))

;; удаление блока по индексу
(defn delete-block [blocks index]
  (if (valid-index? blocks index)
    (reindex-blocks (splice-blocks blocks (dec index) index []))
    (missing-block index)))

;; находит позиции, где блоки изменились (нужно для подсветки при undo)
(defn- changed-indices [before after]
  (into [] (keep-indexed (fn [index block]
                           (when (not= block (get before index))
                             (inc index))))
        after))

;; вычисляет индексы изменившихся блоков для подсветки на клиенте
(defn- affected-indices [op args before after]
  (let [[index destination] args]
    (condp identical? op
      add-block [(count after)]
      insert-after [(inc index)]
      update-block [index]
      set-kind [index]
      split-block [index (inc index)]
      move-block [destination]
      delete-block (if (valid-index? after index) [index] [])
      (changed-indices before after))))

;; атомарно обновляет blocks, last-change и увеличивает version внутри текущего dosync
(defn- save-blocks! [{:keys [blocks version last-change]} result indices]
  (ref-set blocks result)
  (ref-set last-change {:affected-indices indices})
  {:blocks result :version (alter version inc) :affected-indices indices})

;; stm-транзакция: сохраняет прошлый снимок в history и синхронно инкрементирует version
(defn apply-doc-op!
  "Applies a pure block operation. Returns blocks, version and affected indices, or an error."
  [{:keys [blocks history] :as store} op & args]
  (dosync
   (let [previous @blocks
         result (apply op previous args)]
     (if (:error result)
       result
       (do
         (alter history #(vec (take-last 20 (conj % previous))))
         (save-blocks! store result (affected-indices op args previous result)))))))

;; откат за O(1) за счёт иммутабельных векторов в стеке history
(defn undo-doc! [{:keys [blocks history] :as store}]
  (dosync
   (if-let [previous (peek @history)]
     (do
       (alter history pop)
       (save-blocks! store previous (changed-indices @blocks previous)))
     {:error "Нет изменений для отмены"})))

;; запись сообщения чата в stm (держим последние 100)
(defn add-chat-message! [{:keys [messages next-msg-id]} user role text]
  (let [timestamp (str (Instant/now))]
    (dosync
     (let [message {:id @next-msg-id :user user :role role :text text :ts timestamp}]
       (alter next-msg-id inc)
       (alter messages #(vec (take-last 100 (conj % message))))
       message))))

;; авто-регистрация сокета как гостя (нужно для подключения консольным websocat без join)
(defn register-client! [{:keys [clients next-guest-id]} channel]
  (dosync
   (if-let [client (get @clients channel)]
     client
     (let [client {:name (str "Гость-" @next-guest-id) :role "human"}]
       (alter next-guest-id inc)
       (alter clients assoc channel client)
       client))))

;; смена имени и роли клиента после join
(defn update-client! [{:keys [clients]} channel name role]
  (dosync
   (when (contains? @clients channel)
     (let [client {:name name :role role}]
       (alter clients assoc channel client)
       client))))

;; удаление клиента при закрытии сокета
(defn unregister-client! [{:keys [clients]} channel]
  (dosync
   (alter clients dissoc channel)))

;; согласованный снимок всех stm ref внутри одного dosync
(defn snapshot [{:keys [blocks version messages clients last-change]}]
  (dosync
   {:blocks @blocks
    :version @version
    :last-change @last-change
    :messages @messages
    :users (vec (vals @clients))}))
