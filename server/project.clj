(defproject codoc "0.1.0-SNAPSHOT"
  :dependencies [[org.clojure/clojure "1.12.0"]
                 [http-kit "2.8.0"]
                 [org.clojure/data.json "2.5.1"]]
  :main ^:skip-aot codoc.core
  :jvm-opts ["-Dfile.encoding=UTF-8"])
