(ns veil.lsp
  "LSP Client — transport-agnostic Language Server Protocol.

   Defines the message format and request/response protocol.
   Transport (WebSocket, Worker, WASM) is plugged in by the caller.

   Phase 15 of the Veil code editor." {:vs/lang true})

;; ── LSP message types ──────────────────────────────────────────────

(defn initialize-request [root-uri capabilities]
  {:jsonrpc "2.0"
   :id 1
   :method "initialize"
   :params {:rootUri root-uri
            :capabilities (or capabilities {})}})

(defn did-open [uri language-id version text]
  {:jsonrpc "2.0"
   :method "textDocument/didOpen"
   :params {:textDocument {:uri uri
                           :languageId language-id
                           :version version
                           :text text}}})

(defn did-change [uri version changes]
  {:jsonrpc "2.0"
   :method "textDocument/didChange"
   :params {:textDocument {:uri uri :version version}
            :contentChanges changes}})

(defn completion-request [id uri line character]
  {:jsonrpc "2.0"
   :id id
   :method "textDocument/completion"
   :params {:textDocument {:uri uri}
            :position {:line line :character character}}})

(defn hover-request [id uri line character]
  {:jsonrpc "2.0"
   :id id
   :method "textDocument/hover"
   :params {:textDocument {:uri uri}
            :position {:line line :character character}}})

(defn definition-request [id uri line character]
  {:jsonrpc "2.0"
   :id id
   :method "textDocument/definition"
   :params {:textDocument {:uri uri}
            :position {:line line :character character}}})

(defn references-request [id uri line character]
  {:jsonrpc "2.0"
   :id id
   :method "textDocument/references"
   :params {:textDocument {:uri uri}
            :position {:line line :character character}
            :context {:includeDeclaration true}}})

(defn rename-request [id uri line character new-name]
  {:jsonrpc "2.0"
   :id id
   :method "textDocument/rename"
   :params {:textDocument {:uri uri}
            :position {:line line :character character}
            :newName new-name}})

(defn format-request [id uri]
  {:jsonrpc "2.0"
   :id id
   :method "textDocument/formatting"
   :params {:textDocument {:uri uri}
            :options {:tabSize 2 :insertSpaces true}}})

(defn shutdown-request [id]
  {:jsonrpc "2.0" :id id :method "shutdown"})

(defn exit-notification []
  {:jsonrpc "2.0" :method "exit"})

;; ── LSP Client state ───────────────────────────────────────────────

(defn make-lsp-client
  "Create an LSP client state.
   send-fn: (fn [message] ...) — sends JSON-RPC to server.
   Returns client state map."
  [send-fn]
  {:type :lsp-client
   :send send-fn
   :next-id (atom 1)
   :pending {}  ;; id → {:resolve fn :reject fn}
   :initialized false
   :server-capabilities {}})

(defn- next-id! [client]
  (swap! (:next-id client) inc))

(defn lsp-send!
  "Send a message to the LSP server."
  [client msg]
  ((:send client) msg))

(defn lsp-request!
  "Send a request and return the message (caller handles response matching).
   Returns {:id N :message msg}."
  [client method-fn]
  (let [id (next-id! client)
        msg (method-fn id)]
    (lsp-send! client msg)
    {:id id :message msg}))

;; ── Response handling ──────────────────────────────────────────────

(defn parse-diagnostics
  "Parse LSP publishDiagnostics notification into our diagnostic format."
  [params]
  (let [diagnostics (:diagnostics params)]
    (loop [i 0 result []]
      (if (>= i (count diagnostics))
        result
        (let [d (nth diagnostics i)
              range-data (:range d)
              start (:start range-data)
              end-pos (:end range-data)
              severity (case (:severity d)
                         1 :error
                         2 :warning
                         3 :info
                         4 :hint
                         :info)]
          (recur (inc i)
                 (conj result {:from-line (:line start)
                               :from-char (:character start)
                               :to-line (:line end-pos)
                               :to-char (:character end-pos)
                               :severity severity
                               :message (:message d)})))))))

(defn parse-completions
  "Parse LSP completion response into our completion format."
  [result]
  (let [items (if (vector? result) result (:items result))]
    (loop [i 0 completions []]
      (if (or (nil? items) (>= i (count items)))
        completions
        (let [item (nth items i)
              kind (case (:kind item)
                     1 :text 2 :method 3 :function 4 :constructor
                     5 :field 6 :variable 7 :class 8 :interface
                     9 :module 10 :property 13 :keyword 14 :snippet
                     :text)]
          (recur (inc i)
                 (conj completions
                   {:label (:label item)
                    :detail (or (:detail item) "")
                    :apply (or (:insertText item) (:label item))
                    :comp-type kind})))))))
