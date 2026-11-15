(ns test.helpers
  (:require [clojure.string :as str]
            [test.app :as app]))

(defn format-user
  "Format a user for display."
  [user]
  (str (:name user) " <" (:email user) ">"))

(defn create-admin
  "Create an admin user using app/create-user."
  [name email]
  (let [user (app/create-user name email)]
    (assoc user :role :admin)))

(defn validate-and-create
  "Validate then create a user."
  [name email]
  (let [user (app/create-user name email)]
    (when-not (app/validate-user user)
      user)))

(defn summarize-team
  "Summarize a team of users."
  [users]
  (let [summary (app/summarize users)]
    (assoc summary :team true)))
