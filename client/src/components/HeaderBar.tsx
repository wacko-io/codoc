import type { AppState, OnlineUser } from "../types"

interface HeaderBarProps {
  readonly username: string
  readonly version: number
  readonly connectionStatus: AppState["connectionStatus"]
  readonly users: readonly OnlineUser[]
  readonly canExport: boolean
  readonly onExportMarkdown: () => void
  readonly onChangeName: () => void
}

const STATUS_LABEL: Record<AppState["connectionStatus"], string> = {
  connected: "Подключено",
  connecting: "Подключение...",
  disconnected: "Нет связи"
}

export function HeaderBar({
  username,
  version,
  connectionStatus,
  users,
  canExport,
  onExportMarkdown,
  onChangeName
}: HeaderBarProps) {
  return (
    <header className="header-bar">
      <div className="header-left">
        <div className="brand-group">
          <span className="brand-mark" aria-hidden="true">
            CD
          </span>
          <h1 className="brand-title">CoDoc</h1>
        </div>

        <span className="version-tag" title="Версия документа в STM">
          v{version}
        </span>

        <span className={`status-badge status-badge--${connectionStatus}`}>
          <span className="status-dot" aria-hidden="true" />
          {STATUS_LABEL[connectionStatus]}
        </span>
      </div>

      <div className="header-right">
        <div className="users-list" aria-label="Пользователи онлайн">
          {users.map((user, idx) => {
            const isSelf = user.role === "human" && user.name === username
            const pillClass =
              user.role === "bot"
                ? "user-pill user-pill--bot"
                : isSelf
                  ? "user-pill user-pill--self"
                  : "user-pill"

            return (
              <span key={`${user.role}-${user.name}-${idx}`} className={pillClass}>
                {user.role === "bot" ? `@${user.name}` : user.name}
              </span>
            )
          })}
        </div>

        <button
          type="button"
          className="btn"
          disabled={!canExport}
          onClick={onExportMarkdown}
          title="Скачать документ в формате Markdown"
        >
          Экспорт .md
        </button>

        <button type="button" className="btn" onClick={onChangeName}>
          {username ? `Имя: ${username}` : "Войти"}
        </button>
      </div>
    </header>
  )
}