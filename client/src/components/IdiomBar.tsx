// нижняя консоль ручного ввода 13 идиом с историей команд и интерактивной шпаргалкой
import { useRef, useState } from "react"
import type { FormEvent, KeyboardEvent } from "react"

interface IdiomBarProps {
  readonly disabled: boolean
  readonly onSendIdiom: (idiom: string) => void
}

interface IdiomExample {
  readonly syntax: string
  readonly example: string
}

// список всех 13 идиом с примерами для быстрой подстановки на защите
const IDIOM_GUIDE: readonly IdiomExample[] = [
  { syntax: "показать документ", example: "показать документ" },
  { syntax: 'добавить заголовок "<текст>"', example: 'добавить заголовок "Итоги"' },
  { syntax: 'добавить абзац "<текст>"', example: 'добавить абзац "Краткое резюме раздела."' },
  { syntax: 'вставить заголовок после <N> "<текст>"', example: 'вставить заголовок после 0 "Введение"' },
  { syntax: 'вставить абзац после <N> "<текст>"', example: 'вставить абзац после 1 "Пояснение к разделу."' },
  { syntax: 'изменить блок <N> на "<текст>"', example: 'изменить блок 1 на "Обновлённый заголовок"' },
  { syntax: "сделать блок <N> заголовком", example: "сделать блок 2 заголовком" },
  { syntax: "сделать блок <N> абзацем", example: "сделать блок 1 абзацем" },
  { syntax: "разбить блок <N> на позиции <K>", example: "разбить блок 2 на позиции 10" },
  { syntax: "переместить блок <N> на <M>", example: "переместить блок 2 на 1" },
  { syntax: "удалить блок <N>", example: "удалить блок 2" },
  { syntax: 'сказать "<текст>"', example: 'сказать "@bot посчитай статистику"' },
  { syntax: "отменить", example: "отменить" }
]

// консоль ручного ввода идиом с историей по стрелкам и сворачиваемой шпаргалкой
export function IdiomBar({ disabled, onSendIdiom }: IdiomBarProps) {
  const [command, setCommand] = useState("")
  const [history, setHistory] = useState<readonly string[]>([])
  const [historyIndex, setHistoryIndex] = useState<number>(-1)
  const inputRef = useRef<HTMLInputElement>(null)

  // отправляет введённую идиому на сервер и сохраняет её в локальную историю
  function handleSubmit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    const trimmed = command.trim()
    if (!trimmed || disabled) return

    onSendIdiom(trimmed)
    setHistory(prev => (prev[0] === trimmed ? prev : [trimmed, ...prev.slice(0, 19)]))
    setHistoryIndex(-1)
    setCommand("")
  }

  // перелистывание прошлых команд стрелками вверх/вниз
  function handleKeyDown(event: KeyboardEvent<HTMLInputElement>) {
    if (event.key === "ArrowUp" && history.length > 0) {
      event.preventDefault()
      const nextIdx = Math.min(historyIndex + 1, history.length - 1)
      setHistoryIndex(nextIdx)
      setCommand(history[nextIdx])
    } else if (event.key === "ArrowDown" && historyIndex >= 0) {
      event.preventDefault()
      const nextIdx = historyIndex - 1
      setHistoryIndex(nextIdx)
      setCommand(nextIdx >= 0 ? history[nextIdx] : "")
    }
  }

  function handlePickExample(example: string) {
    setCommand(example)
    setHistoryIndex(-1)
    inputRef.current?.focus()
  }

  return (
    <div className="idiom-bar">
      <details className="idiom-cheatsheet">
        <summary className="idiom-cheatsheet-summary">
          Шпаргалка по 13 идиомам (клик подставит пример)
        </summary>
        <div className="idiom-cheatsheet-grid scroll-area">
          {IDIOM_GUIDE.map((item, idx) => (
            <button
              key={item.syntax}
              type="button"
              className="idiom-example-btn"
              onClick={() => handlePickExample(item.example)}
              title={`Подставить: ${item.example}`}
            >
              <span className="idiom-example-num">{idx + 1}.</span>
              <code className="idiom-example-code">{item.syntax}</code>
            </button>
          ))}
        </div>
      </details>

      <form className="idiom-form" onSubmit={handleSubmit}>
        <label htmlFor="codoc-idiom-input" className="sr-only">
          Команда-идиома на естественном языке
        </label>
        <div className="idiom-input-box">
          <span className="idiom-prompt" aria-hidden="true">
            &gt;
          </span>
          <input
            ref={inputRef}
            id="codoc-idiom-input"
            type="text"
            className="idiom-input"
            value={command}
            disabled={disabled}
            placeholder='Введите идиому, например: добавить заголовок "Итоги"'
            onChange={event => setCommand(event.target.value)}
            onKeyDown={handleKeyDown}
          />
        </div>
        <button
          type="submit"
          className="btn"
          disabled={disabled || !command.trim()}
        >
          Выполнить
        </button>
      </form>
    </div>
  )
}