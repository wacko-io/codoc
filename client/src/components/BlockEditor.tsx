// блочный редактор документа: заголовки, абзацы, разбиение по enter, подсветка правок и скелетоны
import { useEffect, useLayoutEffect, useRef, useState } from "react"
import type { KeyboardEvent } from "react"
import {
  idiomAddHeading,
  idiomAddParagraph,
  idiomDeleteBlock,
  idiomEditBlock,
  idiomInsertAfter,
  idiomMoveBlock,
  idiomSay,
  idiomSetKind,
  idiomSplitBlock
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
  readonly lastChange: LastChange | null
  readonly username: string
  readonly structurePending: boolean
  readonly onSendIdiom: (idiom: string) => void
  readonly onStructure: (idiom: string) => void
}

const EDIT_DEBOUNCE_MS = 450
const HIGHLIGHT_MS = 1500
const STRUCTURE_TIMEOUT_MS = 2000

// отдельная строка блока с локальным draft, debounce-отправкой и разбиением по enter
function BlockRow({
  block,
  total,
  disabled,
  highlightRole,
  highlightAuthor,
  lastChange,
  username,
  structurePending,
  onSendIdiom,
  onStructure
}: BlockRowProps) {
  const [draft, setDraft] = useState(block.text)
  const debounceRef = useRef<ReturnType<typeof setTimeout> | null>(null)
  const serverTextRef = useRef(block.text)
  const pendingEditsRef = useRef<string[]>([])

  useLayoutEffect(() => {
    const textChanged = serverTextRef.current !== block.text
    serverTextRef.current = block.text
    const pending = pendingEditsRef.current
    const acknowledged = pending.indexOf(block.text)
    const ownEdit = lastChange?.user === username &&
      lastChange.idiom === idiomEditBlock(block.id, block.text)
    const touchesRow = lastChange?.affected_indices.includes(block.id)

    if (!disabled && acknowledged >= 0 && (ownEdit || (textChanged && !touchesRow))) {
      pending.splice(0, acknowledged + 1)
      return
    }
    if (textChanged || disabled) {
      clearPendingTimer()
      pendingEditsRef.current = []
      if (textChanged) setDraft(block.text)
    }
  }, [block.id, block.text, disabled, lastChange, username])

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

  // отправка изменённого текста блока на сервер
  function commitDraft(nextText: string) {
    clearPendingTimer()
    const pending = pendingEditsRef.current
    if (disabled || nextText === (pending.at(-1) ?? serverTextRef.current)) return
    pending.push(nextText)
    onSendIdiom(idiomEditBlock(block.id, nextText))
  }

  // локальное обновление текста с отложенной отправкой (debounce 450 мс)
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

  // ctrl+enter сразу сохраняет, enter делит абзац на два, shift+enter переносит строку
  function handleKeyDown(event: KeyboardEvent<HTMLTextAreaElement>) {
    if (event.key !== "Enter" || event.nativeEvent.isComposing || event.nativeEvent.keyCode === 229) return

    if (event.ctrlKey || event.metaKey) {
      event.preventDefault()
      commitDraft(draft)
      return
    }

    if (
      !event.shiftKey &&
      !event.altKey
    ) {
      event.preventDefault()

      if (structurePending) return
      const pos = event.currentTarget.selectionStart

      commitDraft(draft)

      if (pos >= 1 && pos < draft.length) {
        onStructure(idiomSplitBlock(block.id, pos))
      } else if (pos === 0 && draft.length > 0) {
        onStructure(idiomInsertAfter(block.id - 1, "paragraph", ""))
      } else {
        onStructure(idiomInsertAfter(block.id, "paragraph", ""))
      }
    }
  }

  // переключение типа блока между заголовком и абзацем
  function handleToggleKind() {
    const nextKind: BlockKind = block.kind === "heading" ? "paragraph" : "heading"
    onSendIdiom(idiomSetKind(block.id, nextKind))
  }

  const isHeading = block.kind === "heading"
  const textareaId = `block-input-${block.id}`
  const highlightClass =
    highlightRole === "bot"
      ? " block-row--changed-bot"
      : highlightRole === "peer"
        ? " block-row--changed-peer"
        : ""

  return (
    <article
      className={`block-row ${isHeading ? "block-row--heading" : "block-row--paragraph"}${highlightClass}`}
    >
      <div className="block-gutter">
        <button
          type="button"
          className={`block-kind-btn ${isHeading ? "block-kind-btn--heading" : ""}`}
          onClick={handleToggleKind}
          disabled={disabled || structurePending}
          title={`Блок #${block.id} · ${isHeading ? "Сделать абзацем" : "Сделать заголовком"}`}
          aria-label={`Блок ${block.id}: переключить тип`}
        >
          {isHeading ? "H1" : "P"}
        </button>
        <span className="block-index" aria-hidden="true">
          #{block.id}
        </span>
      </div>

      <div className="block-content">
        {highlightAuthor && (
          <span
            className={`change-author-badge ${highlightRole === "bot" ? "change-author-badge--bot" : ""}`}
          >
            {highlightRole === "bot" ? `@${highlightAuthor}` : highlightAuthor}
          </span>
        )}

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
      </div>

      <div className="block-actions">
        <button
          type="button"
          className="block-action-btn"
          onClick={() => onStructure(idiomMoveBlock(block.id, block.id - 1))}
          disabled={disabled || structurePending || block.id <= 1}
          title="Переместить выше"
          aria-label={`Переместить блок ${block.id} выше`}
        >
          ↑
        </button>
        <button
          type="button"
          className="block-action-btn"
          onClick={() => onStructure(idiomMoveBlock(block.id, block.id + 1))}
          disabled={disabled || structurePending || block.id >= total}
          title="Переместить ниже"
          aria-label={`Переместить блок ${block.id} ниже`}
        >
          ↓
        </button>
        <button
          type="button"
          className="block-action-btn block-action-btn--danger"
          onClick={() => onStructure(idiomDeleteBlock(block.id))}
          disabled={disabled || structurePending}
          title="Удалить блок"
          aria-label={`Удалить блок ${block.id}`}
        >
          ×
        </button>
      </div>
    </article>
  )
}

// основной редактор документа: подсветка правок, скелетоны и защита от гонок структурных кликов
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
  const [structurePending, setStructurePending] = useState(false)
  const pendingStructureRef = useRef<{
    idiom: string
    version: number
    timer: ReturnType<typeof setTimeout>
  } | null>(null)

  function clearPendingStructure() {
    const pending = pendingStructureRef.current
    if (!pending) return
    clearTimeout(pending.timer)
    pendingStructureRef.current = null
    setStructurePending(false)
  }

  function sendStructure(idiom: string) {
    if (disabled || pendingStructureRef.current) return
    const timer = setTimeout(clearPendingStructure, STRUCTURE_TIMEOUT_MS)
    pendingStructureRef.current = { idiom, version, timer }
    setStructurePending(true)
    onSendIdiom(idiom)
  }

  useLayoutEffect(() => {
    const pending = pendingStructureRef.current
    if (disabled || (pending && version !== pending.version &&
        lastChange?.user === username && lastChange.idiom === pending.idiom)) {
      clearPendingStructure()
    }
  }, [disabled, lastChange, username, version])

  useEffect(() => {
    return () => {
      const pending = pendingStructureRef.current
      if (pending) clearTimeout(pending.timer)
    }
  }, [])

  useEffect(() => {
    if (!lastChange || lastChange.affected_indices.length === 0) {
      setActiveChange(null)
      return
    }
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
        <div className="document-sheet">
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
                lastChange={lastChange}
                username={username}
                structurePending={structurePending}
                onSendIdiom={onSendIdiom}
                onStructure={sendStructure}
              />
            )
          })}
        </div>
      ) : (
        <div className="empty-slot">
          <p className="empty-slot-text">
            Документ пуст. Начните с заголовка или попросите бота создать шаблон.
          </p>
          <div className="editor-toolbar-group">
            <button type="button" className="btn" disabled={disabled || structurePending}
              onClick={() => sendStructure(idiomAddHeading(""))}>
              Создать заголовок
            </button>
            <button type="button" className="btn" disabled={disabled}
              onClick={() => onSendIdiom(idiomSay("@bot создай шаблон отчёта"))}>
              Попросить @bot
            </button>
          </div>
        </div>
      )}

      <div className="editor-toolbar">
        <div className="editor-toolbar-group">
          <button
            type="button"
            className="btn"
            disabled={disabled || structurePending}
            onClick={() => sendStructure(idiomAddHeading(""))}
          >
            + Заголовок
          </button>
          <button
            type="button"
            className="btn"
            disabled={disabled || structurePending}
            onClick={() => sendStructure(idiomAddParagraph(""))}
          >
            + Абзац
          </button>
        </div>

        <span className="editor-hint">
          <kbd className="kbd">Enter</kbd> - разбить · <kbd className="kbd">Shift</kbd>+
          <kbd className="kbd">Enter</kbd> - перенос
        </span>
      </div>
    </div>
  )
}
