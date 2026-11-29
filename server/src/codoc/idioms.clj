(ns codoc.idioms
  (:require [clojure.string :as str]
            [codoc.state :as state]))

(def ^:private quoted-pattern "\"((?:[^\"\\\\]|\\\\.)*)\"")

(def ^:private unknown-command-error
  {:error "Неизвестная команда. Пример: добавить заголовок \"...\""})

(defn unescape-text
  "Раскрывает экранированные последовательности \\\", \\n и \\\\ внутри кавычек."
  [s]
  (str/replace s #"\\(.)"
               (fn [[whole ch]]
                 (case ch
                   "\"" "\""
                   "n"  "\n"
                   "\\" "\\"
                   whole))))

(defn- normalize-kind [word]
  (case (str/lower-case word)
    ("заголовок" "заголовком") "heading"
    ("абзац" "абзацем")        "paragraph"
    nil))

(defn- re-match [pattern text]
  (re-matches (re-pattern (str "(?iu)^" pattern "$")) text))

(defn parse-idiom
  "Чистая функция: разбирает русскоязычную идиому в карту команды или {:error ...}."
  [raw-text]
  (if-not (string? raw-text)
    unknown-command-error
    (let [text (str/trim raw-text)]
      (cond
        (re-match "показать\\s+документ" text)
        {:op :show}

        (re-match "отменить" text)
        {:op :undo}

        :else
        (or
         (when-let [[_ kind-word body]
                    (re-match (str "добавить\\s+(заголовок|абзац)\\s+" quoted-pattern) text)]
           {:op :add
            :kind (normalize-kind kind-word)
            :text (unescape-text body)})

         (when-let [[_ kind-word idx-str body]
                    (re-match (str "вставить\\s+(заголовок|абзац)\\s+после\\s+(\\d+)\\s+" quoted-pattern) text)]
           (when-let [idx (parse-long idx-str)]
             {:op :insert-after
              :index idx
              :kind (normalize-kind kind-word)
              :text (unescape-text body)}))

         (when-let [[_ idx-str body]
                    (re-match (str "изменить\\s+блок\\s+(\\d+)\\s+на\\s+" quoted-pattern) text)]
           (when-let [idx (parse-long idx-str)]
             {:op :edit
              :index idx
              :text (unescape-text body)}))

         (when-let [[_ idx-str kind-word]
                    (re-match "сделать\\s+блок\\s+(\\d+)\\s+(заголовком|абзацем)" text)]
           (when-let [idx (parse-long idx-str)]
             {:op :set-kind
              :index idx
              :kind (normalize-kind kind-word)}))

         (when-let [[_ idx-str pos-str]
                    (re-match "разбить\\s+блок\\s+(\\d+)\\s+на\\s+позиции\\s+(\\d+)" text)]
           (when-let [idx (parse-long idx-str)]
             (when-let [pos (parse-long pos-str)]
               {:op :split
                :index idx
                :pos pos})))

         (when-let [[_ from-str to-str]
                    (re-match "переместить\\s+блок\\s+(\\d+)\\s+на\\s+(\\d+)" text)]
           (when-let [from (parse-long from-str)]
             (when-let [to (parse-long to-str)]
               {:op :move
                :from from
                :to to})))

         (when-let [[_ idx-str]
                    (re-match "удалить\\s+блок\\s+(\\d+)" text)]
           (when-let [idx (parse-long idx-str)]
             {:op :delete
              :index idx}))

         (when-let [[_ body]
                    (re-match (str "сказать\\s+" quoted-pattern) text)]
           {:op :say
            :text (unescape-text body)})

         unknown-command-error)))))

(defn- affected-indices [cmd blocks]
  (case (:op cmd)
    :add          [(count blocks)]
    :insert-after [(inc (:index cmd))]
    :edit         [(:index cmd)]
    :set-kind     [(:index cmd)]
    :split        [(:index cmd) (inc (:index cmd))]
    :move         [(:to cmd)]
    :delete       []
    :undo         []
    []))

(defn- run-doc-command! [store cmd]
  (case (:op cmd)
    :add          (state/apply-doc-op! store state/add-block (:kind cmd) (:text cmd))
    :insert-after (state/apply-doc-op! store state/insert-after (:index cmd) (:kind cmd) (:text cmd))
    :edit         (state/apply-doc-op! store state/update-block (:index cmd) (:text cmd))
    :set-kind     (state/apply-doc-op! store state/set-kind (:index cmd) (:kind cmd))
    :split        (state/apply-doc-op! store state/split-block (:index cmd) (:pos cmd))
    :move         (state/apply-doc-op! store state/move-block (:from cmd) (:to cmd))
    :delete       (state/apply-doc-op! store state/delete-block (:index cmd))
    :undo         (state/undo-doc! store)))

(defn execute-idiom!
  "Разбирает идиому и применяет её к STM-хранилищу.
   Возвращает карту результата {:kind :sync|:chat|:show|:error ...}."
  [store user role raw-text]
  (let [cmd (parse-idiom raw-text)]
    (cond
      (:error cmd)
      {:kind :error :message (:error cmd)}

      (= :show (:op cmd))
      {:kind :show :snapshot (state/snapshot store)}

      (= :say (:op cmd))
      (if (str/blank? (:text cmd))
        {:kind :error :message "Сообщение чата не может быть пустым"}
        {:kind :chat :message (state/add-chat-message! store user role (:text cmd))})

      :else
      (let [res (run-doc-command! store cmd)]
        (if (:error res)
          {:kind :error :message (:error res)}
          {:kind :sync
           :snapshot (state/snapshot store)
           :last-change {:user user
                         :idiom (str/trim raw-text)
                         :affected-indices (affected-indices cmd (:blocks res))}})))))