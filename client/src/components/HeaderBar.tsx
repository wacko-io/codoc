// верхняя шапка: логотип codoc, статус ws, аватары онлайн-участников, экспорт .md и профиль
import type { AppState, OnlineUser } from "../types"

interface HeaderBarProps {
  readonly username: string
  readonly connectionStatus: AppState["connectionStatus"]
  readonly users: readonly OnlineUser[]
  readonly canExport: boolean
  readonly onExportMarkdown: () => void
  readonly onChangeName: () => void
}

const STATUS_LABEL: Record<AppState["connectionStatus"], string> = {
  connected: "Синхронизировано",
  connecting: "Переподключение...",
  disconnected: "Нет связи"
}

// первая буква имени для круглого аватара участника
function getInitial(name: string): string {
  return name.trim().slice(0, 1).toUpperCase() || "?"
}

// верхняя панель: логотип, спокойный ws-статус, аватары участников, экспорт и профиль
export function HeaderBar({
  username,
  connectionStatus,
  users,
  canExport,
  onExportMarkdown,
  onChangeName
}: HeaderBarProps) {
  const peerUsers = users.filter(
    user => !(user.role === "human" && username && user.name === username)
  )

  return (
    <header className="header-bar">
      <div className="header-left">
        <div className="brand-group">
          <img
            src="/logo.png"
            alt=""
            className="brand-logo"
            width={24}
            height={24}
          />
          <h1 className="brand-title">codoc</h1>
        </div>

        <span
          className={`status-badge status-badge--${connectionStatus}`}
          title={
            connectionStatus === "connected"
              ? "WebSocket подключён, синхронизация в реальном времени"
              : undefined
          }
        >
          <span className="status-dot" aria-hidden="true" />
          {STATUS_LABEL[connectionStatus]}
        </span>
      </div>

      <div className="header-right">
        {peerUsers.length > 0 && (
          <>
            <div className="presence-group" aria-label="Участники онлайн">
              {peerUsers.map((user, idx) => {
                const isBot = user.role === "bot"
                return (
                  <span
                    key={`${user.role}-${user.name}-${idx}`}
                    className={`presence-item ${isBot ? "presence-item--bot" : ""}`}
                    title={isBot ? "AI-бот в сети" : `${user.name} в сети`}
                  >
                    <span className={`presence-avatar ${isBot ? "presence-avatar--bot" : ""}`}>
                      {isBot ? "AI" : getInitial(user.name)}
                      <span className="presence-online-dot" aria-hidden="true" />
                    </span>
                    <span className="presence-name">
                      {isBot ? `@${user.name}` : user.name}
                    </span>
                  </span>
                )
              })}
            </div>
            <span className="header-divider" aria-hidden="true" />
          </>
        )}

        <div className="header-actions">
          <button
            type="button"
            className="btn"
            disabled={!canExport}
            onClick={onExportMarkdown}
            title="Скачать документ в формате Markdown"
          >
            Экспорт .md
          </button>

          <button
            type="button"
            className="btn btn--profile"
            onClick={onChangeName}
            title="Сменить имя пользователя"
          >
            <svg
              className="profile-icon"
              width="14"
              height="14"
              viewBox="0 0 24 24"
              fill="none"
              stroke="currentColor"
              strokeWidth="2"
              strokeLinecap="round"
              strokeLinejoin="round"
              aria-hidden="true"
            >
              <circle cx="12" cy="8" r="4" />
              <path d="M20 21a8 8 0 0 0-16 0" />
            </svg>
            <span>{username || "Войти"}</span>
          </button>
        </div>
      </div>
    </header>
  )
}