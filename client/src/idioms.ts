// чистые функции сборки 13 команд-идиом для отправки на clojure-сервер
import type { BlockKind } from "./types"

// экранируем спецсимволы внутри кавычек перед отправкой идиомы на сервер
export function escapeIdiomText(text: string): string {
  return text.replaceAll("\\", "\\\\").replaceAll('"', '\\"').replaceAll("\n", "\\n")
}

function quote(text: string): string {
  return '"' + escapeIdiomText(text) + '"'
}

// чистые конструкторы всех 13 русскоязычных идиом
export const idiomShow = () => "показать документ"
export const idiomUndo = () => "отменить"
export const idiomAddHeading = (text: string) => "добавить заголовок " + quote(text)
export const idiomAddParagraph = (text: string) => "добавить абзац " + quote(text)
export const idiomSay = (text: string) => "сказать " + quote(text)

export function idiomInsertAfter(index: number, kind: BlockKind, text: string): string {
  const noun = kind === "heading" ? "заголовок" : "абзац"
  return `вставить ${noun} после ${index} ${quote(text)}`
}

export const idiomEditBlock = (index: number, text: string) =>
  `изменить блок ${index} на ${quote(text)}`

export function idiomSetKind(index: number, kind: BlockKind): string {
  const noun = kind === "heading" ? "заголовком" : "абзацем"
  return `сделать блок ${index} ${noun}`
}

export const idiomSplitBlock = (index: number, position: number) =>
  `разбить блок ${index} на позиции ${position}`

export const idiomMoveBlock = (from: number, to: number) =>
  `переместить блок ${from} на ${to}`

export const idiomDeleteBlock = (index: number) => `удалить блок ${index}`
