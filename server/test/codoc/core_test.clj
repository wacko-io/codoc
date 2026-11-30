(ns codoc.core-test
  (:require [clojure.test :refer [are deftest is]]
            [codoc.idioms :refer [parse-idiom]]
            [codoc.state :as state]))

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
    (is (= {:blocks blocks :version (+ version 2)} (state/undo-doc! store)))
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
