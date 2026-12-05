import { useEffect, useRef, useState } from "react"
import type { FormEvent, KeyboardEvent } from "react"
import { idiomSay } from "../idioms"
import type { BotStatus, ChatMessage } from "../types"

interface ChatPanelProps {
  readonly messages: readonly ChatMessage[]
  readonly username: string
  readonly botStatus: BotStatus
  readonly disabled: boolean
  readonly onSendIdiom: (idiom: string) => void
}

const BOT_PRESETS = [
  "@bot проверь структуру",
  "@bot посчитай статистику",
  "@bot создай шаблон отчёта"
] as const

function formatTime(iso: string): string {
  const date = new Date(iso)
  if (Number.isNaN(date.getTime())) return ""
  return date.toLocaleTimeString("ru-RU", {
    hour: "2-digit",
    minute: "2-digit"
  })
}

function getBotStatusText(botStatus: BotStatus): string {
  if (botStatus.detail.trim()) return botStatus.detail
  if (botStatus.status === "editing") return "Бот редактирует документ..."
  return "Бот думает..."
}

export function ChatPanel({
  messages,
  username,
  botStatus,
  disabled,
  onSendIdiom
}: ChatPanelProps) {
  const [draft, setDraft] = useState("")
  const inputRef = useRef<HTMLTextAreaElement>(null)
  const feedEndRef = useRef<HTMLDivElement>(null)

  useEffect(() => {
    feedEndRef.current?.scrollIntoView({ block: "end" })
  }, [messages.length, botStatus.status])

  function submitMessage() {
    const trimmed = draft.trim()
    if (!trimmed || disabled) return
    onSendIdiom(idiomSay(trimmed))
    setDraft("")
  }

  function handleSubmit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    submitMessage()
  }

  function handleKeyDown(event: KeyboardEvent<HTMLTextAreaElement>) {
    if (event.key === "Enter" && !event.shiftKey) {
      event.preventDefault()
      if (event.nativeEvent.isComposing || event.nativeEvent.keyCode === 229) {
        return
      }
      submitMessage()
    }
  }

  function handleInsertBotTag() {
    setDraft(current => {
      const trimmedStart = current.trimStart()
      if (/^@bot\b/i.test(trimmedStart) || /^@бот\b/i.test(trimmedStart)) {
        return current
      }
      return trimmedStart ? `@bot ${trimmedStart}` : "@bot "
    })
    inputRef.current?.focus()
  }

  function handlePresetClick(preset: string) {
    if (disabled) return
    onSendIdiom(idiomSay(preset))
  }

  const isBotBusy = botStatus.status !== "idle"

  return (
    <div className="chat-panel">
      <div className="chat-feed scroll-area" aria-live="polite">
        {messages.length > 0 ? (
          <div className="chat-list">
            {messages.map(msg => {
              const isBot = msg.role === "bot"
              const isSelf = !isBot && msg.user === username
              const time = formatTime(msg.ts)

              return (
                <article
                  key={msg.id}
                  className={`chat-msg ${isBot ? "chat-msg--bot" : isSelf ? "chat-msg--self" : ""}`}
                >
                  <header className="chat-msg-header">
                    <span className={`chat-author ${isBot ? "chat-author--bot" : ""}`}>
                      {isBot ? `@${msg.user}` : msg.user}
                    </span>
                    {time && <time className="chat-time">{time}</time>}
                  </header>
                  <p className="chat-msg-text">{msg.text}</p>
                </article>
              )
            })}
            <div ref={feedEndRef} />
          </div>
        ) : (
          <div className="empty-slot">
            Напишите участникам или упомяните <code>@bot</code>, чтобы бот проанализировал
            или отредактировал документ.
          </div>
        )}
      </div>

      {isBotBusy && (
        <div
          className={`bot-status-bar bot-status-bar--${botStatus.status}`}
          role="status"
          aria-live="polite"
        >
          <span className="status-dot" aria-hidden="true" />
          <span className="bot-status-text">{getBotStatusText(botStatus)}</span>
        </div>
      )}

      <div className="chat-presets" aria-label="Быстрые запросы боту">
        {BOT_PRESETS.map(preset => (
          <button
            key={preset}
            type="button"
            className="preset-chip"
            disabled={disabled}
            onClick={() => handlePresetClick(preset)}
            title="Отправить запрос боту"
          >
            {preset}
          </button>
        ))}
      </div>

      <form className="chat-composer" onSubmit={handleSubmit}>
        <label htmlFor="codoc-chat-input" className="sr-only">
          Сообщение в чат
        </label>
        <div className="chat-input-row">
          <button
            type="button"
            className="btn btn--bot-tag"
            disabled={disabled}
            onClick={handleInsertBotTag}
            title="Подставить @bot в начало сообщения"
          >
            + @bot
          </button>

          <textarea
            ref={inputRef}
            id="codoc-chat-input"
            className="chat-input"
            rows={1}
            value={draft}
            disabled={disabled}
            placeholder="Напишите в чат или @bot..."
            onChange={event => setDraft(event.target.value)}
            onKeyDown={handleKeyDown}
          />

          <button
            type="submit"
            className="btn btn--primary"
            disabled={disabled || !draft.trim()}
          >
            Отправить
          </button>
        </div>
      </form>
    </div>
  )
}