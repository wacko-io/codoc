import { useEffect, useReducer, useRef, useState } from "react"
import type { FormEvent, SyntheticEvent } from "react"
import { HeaderBar } from "./components/HeaderBar"
import { USERNAME_STORAGE_KEY, appReducer, initialState } from "./store"
import { createWsClient } from "./ws"

function persistUsername(name: string): void {
  try {
    globalThis.sessionStorage?.setItem(USERNAME_STORAGE_KEY, name)
  } catch {
    // sessionStorage unavailable
  }
}

export function App() {
  const [state, dispatch] = useReducer(appReducer, initialState)
  const [isNameModalOpen, setIsNameModalOpen] = useState(!initialState.username)
  const [nameDraft, setNameDraft] = useState(initialState.username)
  const dialogRef = useRef<HTMLDialogElement>(null)
  const wsRef = useRef<ReturnType<typeof createWsClient> | null>(null)

  useEffect(() => {
    const client = createWsClient({
      onEvent: event => dispatch({ type: "SERVER_EVENT", event }),
      onStatus: status => dispatch({ type: "WS_STATUS", status })
    })
    wsRef.current = client
    return () => {
      client.disconnect()
      wsRef.current = null
    }
  }, [])

  useEffect(() => {
    if (!state.username) return
    wsRef.current?.connect(state.username)
  }, [state.username])

  useEffect(() => {
    const dialog = dialogRef.current
    if (!dialog) return

    if (isNameModalOpen && !dialog.open) {
      dialog.showModal()
    } else if (!isNameModalOpen && dialog.open) {
      dialog.close()
    }
  }, [isNameModalOpen])

  function handleOpenRename() {
    setNameDraft(state.username)
    setIsNameModalOpen(true)
  }

  function handleNameSubmit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    const trimmed = nameDraft.trim()
    if (!trimmed) return

    persistUsername(trimmed)
    dispatch({ type: "SET_USER", username: trimmed })
    setIsNameModalOpen(false)
  }

  function handleDialogCancel(event: SyntheticEvent<HTMLDialogElement>) {
    if (!state.username) {
      event.preventDefault()
      return
    }
    setIsNameModalOpen(false)
  }

  return (
    <div className="app-shell">
      <HeaderBar
        username={state.username}
        version={state.version}
        connectionStatus={state.connectionStatus}
        users={state.users}
        onChangeName={handleOpenRename}
      />

      {state.lastError && (
        <div className="error-banner" role="alert">
          <span>{state.lastError}</span>
          <button
            type="button"
            className="btn btn--ghost"
            onClick={() => dispatch({ type: "CLEAR_ERROR" })}
          >
            Скрыть
          </button>
        </div>
      )}

      <main className="workspace-grid">
        <section className="editor-pane" aria-label="Редактор документа">
          <div className="pane-header">
            <h2 className="pane-title">Документ</h2>
            <span className="pane-meta">блоков: {state.blocks.length}</span>
          </div>

          <div className="pane-body scroll-area">
            {state.blocks.length > 0 ? (
              <div className="doc-preview-list">
                {state.blocks.map(block => (
                  <article key={block.id} className="doc-preview-block">
                    <div className="doc-preview-index">
                      #{block.id} · {block.kind === "heading" ? "Заголовок" : "Абзац"}
                    </div>
                    {block.kind === "heading" ? (
                      <h3 className="doc-preview-heading">{block.text}</h3>
                    ) : (
                      <p className="doc-preview-paragraph">{block.text}</p>
                    )}
                  </article>
                ))}
              </div>
            ) : (
              <div className="empty-slot">
                Подключение к серверу — блоки документа появятся здесь автоматически.
              </div>
            )}
          </div>

          <div className="pane-footer">
            <span className="pane-meta">
              Панель команд-идиом будет подключена в следующем этапе
            </span>
          </div>
        </section>

        <aside className="chat-pane" aria-label="Чат и бот">
          <div className="pane-header">
            <h2 className="pane-title">Чат и @bot</h2>
            <span className="pane-meta">сообщений: {state.messages.length}</span>
          </div>

          <div className="pane-body scroll-area">
            {state.messages.length > 0 ? (
              <div className="doc-preview-list">
                {state.messages.map(msg => (
                  <div key={msg.id} className="doc-preview-block">
                    <div className="doc-preview-index">
                      {msg.role === "bot" ? `@${msg.user}` : msg.user}
                    </div>
                    <p className="doc-preview-paragraph">{msg.text}</p>
                  </div>
                ))}
              </div>
            ) : (
              <div className="empty-slot">
                Лента чата и управление @bot появятся здесь.
              </div>
            )}
          </div>
        </aside>
      </main>

      <dialog
        ref={dialogRef}
        className="user-dialog"
        aria-labelledby="user-dialog-title"
        onCancel={handleDialogCancel}
      >
        <form className="dialog-body" onSubmit={handleNameSubmit}>
          <h1 id="user-dialog-title" className="dialog-title">
            {state.username ? "Сменить имя" : "Вход в CoDoc"}
          </h1>
          <p className="dialog-subtitle">
            Имя отобразится у всех участников документа и в чате.
          </p>

          <div className="field-group">
            <label htmlFor="codoc-username" className="field-label">
              Ваше имя
            </label>
            <input
              id="codoc-username"
              type="text"
              className="text-input"
              value={nameDraft}
              onChange={event => setNameDraft(event.target.value)}
              placeholder="Например, Матвеев"
              maxLength={32}
              required
              autoFocus
            />
          </div>

          <div className="dialog-actions">
            {state.username && (
              <button
                type="button"
                className="btn btn--ghost"
                onClick={() => setIsNameModalOpen(false)}
              >
                Отмена
              </button>
            )}
            <button type="submit" className="btn btn--primary">
              {state.username ? "Сохранить" : "Подключиться"}
            </button>
          </div>
        </form>
      </dialog>
    </div>
  )
}