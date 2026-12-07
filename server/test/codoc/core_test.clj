;; юнит-тесты парсера идиом, операций с блоками и конкурентных stm-транзакций
(ns codoc.core-test
  (:require [clojure.data.json :as json]
            [clojure.test :refer [are deftest is]]
            [codoc.core :as core]
            [codoc.idioms :refer [parse-idiom]]
            [codoc.state :as state]
            [org.httpkit.server :as http]))

;; проверка разбора всех 13 идиом и отклонения битых строк
(deftest parse-commands
  (are [command expected] (= expected (parse-idiom command))
    "показать документ" {:op :show}
    "отменить" {:op :undo}
    "добавить заголовок \"А\"" {:op :add :kind "heading" :text "А"}
    "добавить абзац \"Б\"" {:op :add :kind "paragraph" :text "Б"}
    "вставить заголовок после 0 \"А\"" {:op :insert-after :index 0 :kind "heading" :text "А"}
    "вставить абзац после 2 \"Б\"" {:op :insert-after :index 2 :kind "paragraph" :text "Б"}
    "изменить блок 2 на \"В\"" {:op :edit :index 2 :text "В"}
    "сделать блок 1 заголовком" {:op :set-kind :index 1 :kind "heading"}
    "сделать блок 2 абзацем" {:op :set-kind :index 2 :kind "paragraph"}
    "разбить блок 3 на позиции 4" {:op :split :index 3 :pos 4}
    "переместить блок 2 на 1" {:op :move :from 2 :to 1}
    "удалить блок 2" {:op :delete :index 2}
    "сказать \"А\\n\\\"Б\\\"\"" {:op :say :text "А\n\"Б\""})
  (doseq [command ["" "стереть всё" "удалить блок А" "сказать без кавычек"]]
    (is (:error (parse-idiom command)) command)))

;; проверка чистых операций редактирования и перенумерации блоков
(deftest edit-blocks
  (let [a {:id 1 :kind "heading" :text "АБ"}
        b {:id 2 :kind "paragraph" :text "В"}
        blocks [a b]]
    (is (= blocks (state/add-block [a] "paragraph" "В")))
    (is (= blocks (state/insert-after [a] 1 "paragraph" "В")))
    (is (= blocks (state/insert-after [(assoc b :id 1)] 0 "heading" "АБ")))
    (is (= [(assoc a :text "Г") b] (state/update-block blocks 1 "Г")))
    (is (= [(assoc a :kind "paragraph") b] (state/set-kind blocks 1 "paragraph")))
    (is (= [{:id 1 :kind "paragraph" :text "А"}
            {:id 2 :kind "paragraph" :text "Б"}
            (assoc b :id 3)] (state/split-block blocks 1 1)))
    (is (= [(assoc b :id 1) (assoc a :id 2)] (state/move-block blocks 2 1)))
    (is (= [(assoc b :id 1)] (state/delete-block blocks 1)))
    (are [result] (:error result)
      (state/insert-after blocks 3 "paragraph" "")
      (state/update-block blocks 0 "")
      (state/set-kind blocks 3 "heading")
      (state/split-block blocks 1 2)
      (state/move-block blocks 2 0)
      (state/delete-block blocks 3))))

(deftest undo-change
  (let [store (state/create-store)
        {:keys [blocks version]} (state/snapshot store)]
    (state/apply-doc-op! store state/delete-block 1)
    (is (= {:blocks blocks :version (+ version 2) :affected-indices [1 2]}
           (state/undo-doc! store)))
    (is (:error (state/undo-doc! store)))))

(deftest concurrent-additions
  (let [store (state/create-store)
        initial (state/snapshot store)
        texts (mapv #(str "Абзац " %) (range 20))
        start (promise)
        workers (mapv (fn [text]
                        (future
                          @start
                          (state/apply-doc-op! store state/add-block "paragraph" text)))
                      texts)]
    (deliver start true)
    (run! deref workers)
    (let [{:keys [blocks version]} (state/snapshot store)
          initial-count (count (:blocks initial))]
      (is (= (+ initial-count 20) (count blocks)))
      (is (= (+ (:version initial) 20) version))
      (is (= (set texts) (set (map :text (drop initial-count blocks)))))
      (is (apply distinct? (map :id blocks))))))

(deftest affected-indices
  (let [store (state/create-store)]
    (is (nil? (:last-change (state/snapshot store))))
    (doseq [[op args indices] [[state/add-block ["heading" "АБ"] [3]]
                               [state/insert-after [0 "paragraph" "В"] [1]]
                               [state/update-block [4 "АБВГ"] [4]]
                               [state/set-kind [4 "paragraph"] [4]]
                               [state/split-block [4 2] [4 5]]
                               [state/move-block [5 2] [2]]
                               [state/delete-block [2] [2]]
                               [state/delete-block [4] []]]]
      (is (= indices (:affected-indices (apply state/apply-doc-op! store op args))))
      (is (= indices (get-in (state/snapshot store) [:last-change :affected-indices]))))
    (is (= [4] (:affected-indices (state/undo-doc! store))))))

(deftest chat-history-keeps-last-100
  (let [store (state/create-store)]
    (doseq [id (range 1 124)]
      (is (= id (:id (state/add-chat-message! store "Автор" "human" (str id))))))
    (let [{:keys [messages version]} (state/snapshot store)]
      (is (vector? messages))
      (is (= (vec (range 24 124)) (mapv :id messages)))
      (is (= 1 version)))))

(deftest websocket-change-and-errors
  (let [store (state/create-store)
        received (ref [])]
    (state/register-client! store :human)
    (with-redefs [http/open? (constantly true)
                  http/send! (fn [_ encoded]
                               (dosync (alter received conj (json/read-str encoded :key-fn keyword)))
                               true)]
      (doseq [command ["  " "сказать \" \"" "изменить блок 9 на \"Текст\""
                       "разбить блок 1 на позиции 0" "разбить блок 1 на позиции 99"]]
        (#'core/receive! store :human command))
      (is (= ["Введите текст команды"
              "Сообщение чата не может быть пустым"
              "Блок #9 не существует"
              "Для разбиения блока #1 укажите позицию от 1 до 13"
              "Для разбиения блока #1 укажите позицию от 1 до 13"]
             (mapv :message @received)))
      (is (= 1 (:version (state/snapshot store))))
      (is (nil? (:last-change (state/snapshot store))))
      (#'core/receive! store :human "вставить абзац после 0 \"\"")
      (is (= "" (get-in (peek @received) [:blocks 0 :text])))
      (#'core/receive! store :human "удалить блок 1")
      (is (= {:user "Гость-1" :idiom "удалить блок 1" :affected_indices [1]}
             (:last_change (peek @received))))
      (#'core/receive! store :human "показать документ")
      (is (= (peek @received) (nth @received (- (count @received) 2)))))))

(deftest broadcast-removes-failed-channels
  (let [store (state/create-store)
        seen (ref [])
        attempts (ref [])
        closed (ref [])]
    (doseq [channel [:closed :refused :broken :healthy]]
      (state/register-client! store channel))
    (with-redefs [http/open? #(not= :closed %)
                  http/close (fn [channel] (dosync (alter closed conj channel)))
                  http/send! (fn [channel encoded]
                               (dosync (alter attempts conj channel))
                               (case channel
                                 :broken (throw (java.io.IOException. "socket closed"))
                                 :refused false
                                 :healthy (do (dosync (alter seen conj
                                                             (json/read-str encoded :key-fn keyword)))
                                              true)))]
      (#'core/receive! store :healthy "сказать \"Привет\""))
    (is (= #{:refused :broken :healthy} (set @attempts)))
    (is (= #{:closed :refused :broken} (set @closed)))
    (is (= [:healthy] (vec (keys @(:clients store)))))
    (is (= ["chat_event" "state_sync"] (mapv :type @seen)))
    (is (= [{:name "Гость-4" :role "human"}] (:users (peek @seen))))))
