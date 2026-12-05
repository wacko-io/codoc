import { useEffect, useRef, useState } from "react"
import type { KeyboardEvent } from "react"
import {
  idiomAddHeading,
  idiomAddParagraph,
  idiomDeleteBlock,
  idiomEditBlock,
  idiomInsertAfter,
  idiomMoveBlock,
  idiomSetKind,
  idiomSplitBlock,
  idiomUndo
} from "../idioms"
import type { BlockKind, DocumentBlock, LastChange } from "../types"

interface BlockEditorProps {
  readonly blocks: readonly DocumentBlock[]
  readonly version: number
  readonly lastChange: LastChange | null
  readonly username: string
  readonly isConnecting: boolean
  readonly disabled: boolean
  readonly onSendIdiom: (idiom: string) => void
}

interface BlockRowProps {
  readonly block: DocumentBlock
  readonly total: number
  readonly disabled: boolean
  readonly highlightRole: "bot" | "peer" | null
  readonly highlightAuthor: string | null
  readonly onSendIdiom: (idiom: string) => void
}

const EDIT_DEBOUNCE_MS = 450
const HIGHLIGHT_MS = 1500

function BlockRow({
  block,
  total,
  disabled,
  highlightRole,
  highlightAuthor,
  onSendIdiom
}: BlockRowProps) {
  const [draft, setDraft] = useState(block.text)
  const debounceRef = useRef<ReturnType<typeof setTimeout> | null>(null)
  const lastSentRef = useRef<string | null>(null)

  useEffect(() => {
    if (lastSentRef.current === block.text) {
      lastSentRef.current = null
      return
    }
    setDraft(block.text)
  }, [block.text])

  useEffect(() => {
    return () => {
      if (debounceRef.current !== null) {
        clearTimeout(debounceRef.current)
      }
    }
  }, [])

  function clearPendingTimer() {
    if (debounceRef.current !== null) {
      clearTimeout(debounceRef.current)
      debounceRef.current = null
    }
  }

  function commitDraft(nextText: string) {
    clearPendingTimer()
    if (nextText === block.text) return
    lastSentRef.current = nextText
    onSendIdiom(idiomEditBlock(block.id, nextText))
  }

  function handleChange(nextText: string) {
    setDraft(nextText)
    clearPendingTimer()
    debounceRef.current = setTimeout(() => {
      debounceRef.current = null
      commitDraft(nextText)
    }, EDIT_DEBOUNCE_MS)
  }

  function handleBlur() {
    commitDraft(draft)
  }

  function handleKeyDown(event: KeyboardEvent<HTMLTextAreaElement>) {
    if ((event.ctrlKey || event.metaKey) && event.key === "Enter") {
      event.preventDefault()
      commitDraft(draft)
      return
    }

    if (
      event.key === "Enter" &&
      !event.shiftKey &&
      !event.ctrlKey &&
      !event.metaKey &&
      !event.altKey
    ) {
      event.preventDefault()

      // IME-safe check (covers both standard isComposing and Safari keyCode 229)
      if (event.nativeEvent.isComposing || event.nativeEvent.keyCode === 229) {
        return
      }

      clearPendingTimer()
      const pos = event.currentTarget.selectionStart

      // Flush unsent text first so server splits the latest text in strict FIFO order
      if (draft !== block.text) {
        lastSentRef.current = draft
        onSendIdiom(idiomEditBlock(block.id, draft))
      }

      if (pos >= 1 && pos < draft.length) {
        onSendIdiom(idiomSplitBlock(block.id, pos))
      } else if (pos === 0 && draft.length > 0) {
        onSendIdiom(idiomInsertAfter(block.id - 1, "paragraph", ""))
      } else {
        onSendIdiom(idiomInsertAfter(block.id, "paragraph", ""))
      }
    }
  }

  function handleToggleKind() {
    const nextKind: BlockKind = block.kind === "heading" ? "paragraph" : "heading"
    onSendIdiom(idiomSetKind(block.id, nextKind))
  }

  const isHeading = block.kind === "heading"
  const textareaId = `block-input-${block.id}`
  const highlightClass =
    highlightRole === "bot"
      ? " block-card--changed-bot"
      : highlightRole === "peer"
        ? " block-card--changed-peer"
        : ""

  return (
    <article
      className={`block-card ${isHeading ? "block-card--heading" : "block-card--paragraph"}${highlightClass}`}
    >
      <div className="block-meta">
        <span className="block-index">#{block.id}</span>
        <button
          type="button"
          className={`block-kind-btn ${isHeading ? "block-kind-btn--heading" : ""}`}
          onClick={handleToggleKind}
          disabled={disabled}
          title={isHeading ? "Сделать абзацем" : "Сделать заголовком"}
          aria-label={`Блок ${block.id}: переключить тип`}
        >
          {isHeading ? "H1" : "P"}
        </button>

        {highlightAuthor && (
          <span
            className={`change-author-badge ${highlightRole === "bot" ? "change-author-badge--bot" : ""}`}
          >
            {highlightRole === "bot" ? `@${highlightAuthor}` : highlightAuthor}
          </span>
        )}

        <div className="block-actions">
          <button
            type="button"
            className="block-action-btn"
            onClick={() => onSendIdiom(idiomMoveBlock(block.id, block.id - 1))}
            disabled={disabled || block.id <= 1}
            title="Переместить выше"
            aria-label={`Переместить блок ${block.id} выше`}
          >
            ↑
          </button>
          <button
            type="button"
            className="block-action-btn"
            onClick={() => onSendIdiom(idiomMoveBlock(block.id, block.id + 1))}
            disabled={disabled || block.id >= total}
            title="Переместить ниже"
            aria-label={`Переместить блок ${block.id} ниже`}
          >
            ↓
          </button>
          <button
            type="button"
            className="block-action-btn block-action-btn--danger"
            onClick={() => onSendIdiom(idiomDeleteBlock(block.id))}
            disabled={disabled}
            title="Удалить блок"
            aria-label={`Удалить блок ${block.id}`}
          >
            ×
          </button>
        </div>
      </div>

      <label htmlFor={textareaId} className="sr-only">
        {isHeading ? `Заголовок #${block.id}` : `Абзац #${block.id}`}
      </label>

      <div
        className={`growable-textarea ${isHeading ? "growable-textarea--heading" : "growable-textarea--paragraph"}`}
        data-replicated-value={draft}
      >
        <textarea
          id={textareaId}
          className="block-textarea"
          value={draft}
          rows={1}
          disabled={disabled}
          placeholder={isHeading ? "Введите заголовок..." : "Введите текст абзаца..."}
          onBlur={handleBlur}
          onChange={event => handleChange(event.target.value)}
          onKeyDown={handleKeyDown}
        />
      </div>
    </article>
  )
}

export function BlockEditor({
  blocks,
  version,
  lastChange,
  username,
  isConnecting,
  disabled,
  onSendIdiom
}: BlockEditorProps) {
  const [activeChange, setActiveChange] = useState<LastChange | null>(null)

  useEffect(() => {
    if (!lastChange || lastChange.affected_indices.length === 0) return
    setActiveChange(lastChange)
    const timer = setTimeout(() => setActiveChange(null), HIGHLIGHT_MS)
    return () => clearTimeout(timer)
  }, [version, lastChange])

  if (isConnecting && blocks.length === 0) {
    return (
      <div className="skeleton-list" aria-label="Загрузка документа" aria-busy="true">
        <div className="skeleton-card">
          <div className="skeleton-bar skeleton-bar--title" />
          <div className="skeleton-bar skeleton-bar--short" />
        </div>
        <div className="skeleton-card">
          <div className="skeleton-bar" />
          <div className="skeleton-bar skeleton-bar--medium" />
        </div>
        <div className="skeleton-card">
          <div className="skeleton-bar skeleton-bar--short" />
        </div>
      </div>
    )
  }

  return (
    <div className="block-editor">
      {blocks.length > 0 ? (
        <div className="block-list">
          {blocks.map(block => {
            const isAffected = Boolean(activeChange?.affected_indices.includes(block.id))
            const isBotAuthor = activeChange?.user === "bot"
            const isOtherAuthor = Boolean(activeChange && activeChange.user !== username)
            const highlightRole = !isAffected
              ? null
              : isBotAuthor
                ? "bot"
                : isOtherAuthor
                  ? "peer"
                  : null
            const highlightAuthor = highlightRole && activeChange ? activeChange.user : null

            return (
              <BlockRow
                key={block.id}
                block={block}
                total={blocks.length}
                disabled={disabled}
                highlightRole={highlightRole}
                highlightAuthor={highlightAuthor}
                onSendIdiom={onSendIdiom}
              />
            )
          })}
        </div>
      ) : (
        <div className="empty-slot">
          <p className="empty-slot-text">
            Документ пуст. Добавьте первый заголовок или абзац.
          </p>
        </div>
      )}

      <div className="editor-toolbar">
        <div className="editor-toolbar-group">
          <button
            type="button"
            className="btn"
            disabled={disabled}
            onClick={() => onSendIdiom(idiomAddHeading(""))}
          >
            + Заголовок
          </button>
          <button
            type="button"
            className="btn"
            disabled={disabled}
            onClick={() => onSendIdiom(idiomAddParagraph(""))}
          >
            + Абзац
          </button>
          <button
            type="button"
            className="btn btn--ghost"
            disabled={disabled}
            onClick={() => onSendIdiom(idiomUndo())}
            title="Откатить последнее изменение в STM"
          >
            Отменить
          </button>
        </div>

        <span className="editor-hint">Enter — разбить · Shift+Enter — перенос</span>
      </div>
    </div>
  )
}