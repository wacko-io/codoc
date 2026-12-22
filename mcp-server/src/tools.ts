// реализация 5 mcp-инструментов: doc_stats, get_template, check_structure, notes_store и wiki_lookup
import { randomUUID } from "node:crypto"
import { mkdir, readFile, rename, rm, rmdir, writeFile } from "node:fs/promises"
import { setTimeout as delay } from "node:timers/promises"

const blockKinds = ["heading", "paragraph"] as const

type Arguments = Record<string, unknown>
type Block = { kind: (typeof blockKinds)[number]; text: string }
type Note = { id: number; title: string; body: string }
type StructureIssue = {
  blockIndex: number
  code: "empty_block" | "consecutive_headings" | "long_paragraph" | "duplicate_text"
  message: string
}

interface Tool {
  name: string
  description: string
  inputSchema: Record<string, unknown>
  run: (args: Arguments) => object | Promise<object>
}

export class InvalidToolArguments extends Error {}

export function isObject(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value)
}

const blocksInputSchema = {
  type: "object",
  properties: {
    blocks: {
      type: "array",
      items: {
        type: "object",
        properties: { kind: { type: "string", enum: blockKinds }, text: { type: "string" } },
        required: ["kind", "text"]
      }
    }
  },
  required: ["blocks"]
}

function isBlock(value: unknown): value is Block {
  return isObject(value) &&
    (value.kind === "heading" || value.kind === "paragraph") &&
    typeof value.text === "string"
}

// проверяет и возвращает массив блоков документа для аналитических тулов
function readBlocks({ blocks }: Arguments): readonly Block[] {
  if (!Array.isArray(blocks) || !blocks.every(isBlock)) {
    throw new InvalidToolArguments("blocks должен содержать блоки с kind и text")
  }
  return blocks
}

// считает блоки, заголовки, слова, символы и время чтения документа
function docStats(args: Arguments) {
  const blocks = readBlocks(args)
  let headings = 0
  let words = 0
  let chars = 0

  for (const { kind, text } of blocks) {
    if (kind === "heading") headings++
    words += text.match(/[\p{L}\p{N}][\p{L}\p{N}\p{M}]*/gu)?.length ?? 0
    chars += Array.from(text).length
  }

  return {
    totalBlocks: blocks.length,
    headings,
    paragraphs: blocks.length - headings,
    words,
    chars,
    readingTimeMin: Number((words / 200).toFixed(2))
  }
}

// готовые русскоязычные шаблоны разделов для инструмента get_template
const templates = {
  report: [
    { kind: "heading", text: "Отчёт о работе" },
    { kind: "paragraph", text: "Сформулируйте цель работы и опишите, как её выполняли." },
    { kind: "heading", text: "Результаты и выводы" },
    { kind: "paragraph", text: "Перечислите результаты и сопоставьте их с целью работы." }
  ],
  notes: [
    { kind: "heading", text: "Конспект" },
    { kind: "paragraph", text: "Запишите тему, дату и основные тезисы." },
    { kind: "heading", text: "Вопросы для повторения" },
    { kind: "paragraph", text: "Отметьте вопросы, на которые ещё нужно найти ответ." }
  ],
  plan: [
    { kind: "heading", text: "План работы" },
    { kind: "paragraph", text: "Опишите ожидаемый результат и перечислите шаги по порядку." },
    { kind: "heading", text: "Сроки и ответственные" },
    { kind: "paragraph", text: "Укажите срок и ответственного для каждого шага." }
  ],
  readme: [
    { kind: "heading", text: "О проекте" },
    { kind: "paragraph", text: "Кратко опишите назначение проекта и его основные возможности." },
    { kind: "heading", text: "Установка и запуск" },
    { kind: "paragraph", text: "Укажите требования к окружению и команды для запуска проекта." }
  ]
} satisfies Record<string, readonly Block[]>

// отдаёт готовый русскоязычный шаблон документа по имени
function getTemplate({ name }: Arguments) {
  if (typeof name !== "string" || !Object.hasOwn(templates, name)) {
    throw new InvalidToolArguments("Допустимые имена шаблонов: report, notes, plan, readme")
  }
  return { name, blocks: templates[name as keyof typeof templates] }
}

// ищет структурные проблемы: пустые блоки, два заголовка подряд, длинные абзацы и дубли
function checkStructure(args: Arguments) {
  const blocks = readBlocks(args)
  const issues: StructureIssue[] = []
  const firstTextIndex = new Map<string, number>()

  blocks.forEach(({ kind, text }, index) => {
    const blockIndex = index + 1
    if (text.trim() === "") {
      issues.push({ blockIndex, code: "empty_block", message: "Блок пуст" })
    }
    if (kind === "heading" && blocks[index - 1]?.kind === "heading") {
      issues.push({ blockIndex, code: "consecutive_headings", message: "Два заголовка подряд" })
    }
    if (kind === "paragraph" && Array.from(text).length > 400) {
      issues.push({ blockIndex, code: "long_paragraph", message: "Абзац длиннее 400 символов" })
    }
    const first = firstTextIndex.get(text)
    if (first === undefined) {
      firstTextIndex.set(text, blockIndex)
    } else {
      issues.push({ blockIndex, code: "duplicate_text", message: `Текст повторяет блок #${first}` })
    }
  })

  return { ok: issues.length === 0, issues }
}

const notesFile = new URL("../src/notes.json", import.meta.url)
const notesLock = new URL("notes.json.lock", notesFile)

function isNote(value: unknown): value is Note {
  return isObject(value) && typeof value.id === "number" &&
    Number.isSafeInteger(value.id) && value.id > 0 &&
    typeof value.title === "string" && typeof value.body === "string"
}

async function readNotes(): Promise<Note[]> {
  const notes: unknown = JSON.parse(await readFile(notesFile, "utf8"))
  if (!Array.isArray(notes) || !notes.every(isNote)) {
    throw new Error("Некорректный формат notes.json")
  }
  return notes
}

// блокировка через mkdir защищает notes.json при одновременной записи из нескольких процессов
async function lockNotes() {
  // Несколько MCP-процессов могут добавлять заметки в один файл.
  for (let attempt = 0; ; attempt++) {
    try {
      await mkdir(notesLock)
      return
    } catch (error) {
      if (!isObject(error) || error.code !== "EEXIST" || attempt >= 40) throw error
      await delay(25)
    }
  }
}

// атомарная запись новой заметки через временный файл и rename
async function addNote(title: string, body: string): Promise<Note[]> {
  const pending = new URL(`notes.json.${randomUUID()}.tmp`, notesFile)
  await lockNotes()
  try {
    const notes = await readNotes()
    const id = notes.reduce((max, note) => Math.max(max, note.id), 0) + 1
    if (!Number.isSafeInteger(id)) throw new Error("Исчерпан диапазон идентификаторов заметок")
    notes.push({ id, title, body })
    await writeFile(pending, JSON.stringify(notes, null, 2) + "\n", { flag: "wx" })
    await rename(pending, notesFile)
    return notes
  } finally {
    try {
      await rm(pending, { force: true })
    } finally {
      await rmdir(notesLock)
    }
  }
}

// чтение, поиск и атомарная запись заметок в notes.json с файловым локом
async function notesStore({ op, query, title, body }: Arguments) {
  if (op !== "list" && op !== "search" && op !== "add") {
    throw new InvalidToolArguments("op должен быть list, search или add")
  }
  if ((query !== undefined && typeof query !== "string") ||
      (title !== undefined && typeof title !== "string") ||
      (body !== undefined && typeof body !== "string")) {
    throw new InvalidToolArguments("query, title и body должны быть строками")
  }

  if (op === "add") {
    if (!title?.trim() || !body?.trim()) {
      throw new InvalidToolArguments("Для добавления заметки нужны непустые title и body")
    }
    return { ok: true, notes: await addNote(title.trim(), body) }
  }

  const notes = await readNotes()
  if (op === "list") return { ok: true, notes }

  const needle = query?.trim().toLowerCase() ?? ""
  return {
    ok: true,
    notes: notes.filter(note =>
      note.title.toLowerCase().includes(needle) || note.body.toLowerCase().includes(needle)
    )
  }
}

// Повторная просьба про ту же статью в течение минуты не требует запроса к API.
let lastArticle: { key: string, expires: number, data: object } | undefined

// справка из русской википедии с таймаутом 8 с и оффлайн-фолбэком без исключений
async function wikiLookup({ query }: Arguments) {
  if (typeof query !== "string" || !query.trim()) {
    throw new InvalidToolArguments("query должен быть непустой строкой")
  }

  const trimmed = query.trim()
  const key = trimmed[0].toUpperCase() + trimmed.slice(1)
  if (lastArticle?.key === key && lastArticle.expires > Date.now()) return lastArticle.data

  // В первом абзаце часто есть только определение. Берём вводный раздел статьи.
  const params = new URLSearchParams({
    action: "query", prop: "extracts", exintro: "1", explaintext: "1", exchars: "1200",
    format: "json", formatversion: "2", redirects: "1", titles: trimmed
  })
  const url = `https://ru.wikipedia.org/w/api.php?${params}`

  try {
    const options = {
      headers: {
        Accept: "application/json",
        "User-Agent": "codoc-mcp/1.0 (educational project)"
      },
      signal: AbortSignal.timeout(8000)
    }
    let response = await fetch(url, options)
    if (response.status === 429) {
      const wait = Number(response.headers.get("Retry-After") ?? "1")
      if (wait >= 0 && wait <= 1) {
        await delay(wait * 1000)
        response = await fetch(url, options)
      }
      if (response.status === 429) {
        return { ok: false, reason: "Википедия временно ограничила запросы. Попробуй позже", query: trimmed }
      }
    }

    if (response.status === 404) {
      return { ok: false, reason: "Статья не найдена в Википедии", query: trimmed }
    }
    if (!response.ok) {
      return { ok: false, reason: `HTTP ${response.status} от Wikipedia API`, query: trimmed }
    }

    const payload: unknown = await response.json()
    const pages = isObject(payload) && isObject(payload.query) ? payload.query.pages : null
    const page = Array.isArray(pages) && pages.length === 1 ? pages[0] : null
    if (!isObject(page) || typeof page.title !== "string") {
      return { ok: false, reason: "Некорректный ответ Wikipedia API", query: trimmed }
    }
    if (page.missing || page.invalid) {
      return { ok: false, reason: "Статья не найдена в Википедии", query: trimmed }
    }

    const extract = typeof page.extract === "string" ? page.extract : ""
    const pageUrl = `https://ru.wikipedia.org/wiki/${encodeURIComponent(page.title.replaceAll(" ", "_"))}`
    const data = { ok: true, title: page.title, extract, url: pageUrl }
    lastArticle = { key, expires: Date.now() + 60_000, data }
    return data
  } catch (failure) {
    const isTimeout = failure instanceof Error && failure.name === "TimeoutError"
    return {
      ok: false,
      reason: isTimeout
        ? "Превышен таймаут запроса к Википедии (8 с)"
        : "Не удалось обратиться к Википедии (оффлайн-режим)",
      query: trimmed
    }
  }
}

// реестр всех 5 mcp-инструментов с json-схемами их аргументов
export const tools: readonly Tool[] = [
  {
    name: "doc_stats",
    description: "Подсчитать блоки, слова, символы и время чтения документа",
    inputSchema: blocksInputSchema,
    run: docStats
  },
  {
    name: "get_template",
    description: "Получить русскоязычный шаблон документа по имени",
    inputSchema: {
      type: "object",
      properties: { name: { type: "string", enum: Object.keys(templates) } },
      required: ["name"]
    },
    run: getTemplate
  },
  {
    name: "check_structure",
    description: "Найти пустые блоки, соседние заголовки, длинные абзацы и дубликаты",
    inputSchema: blocksInputSchema,
    run: checkStructure
  },
  {
    name: "notes_store",
    description: "Просмотреть, найти или добавить локальные учебные заметки",
    inputSchema: {
      type: "object",
      properties: {
        op: { type: "string", enum: ["list", "search", "add"] },
        query: { type: "string" },
        title: { type: "string" },
        body: { type: "string" }
      },
      required: ["op"],
      if: { properties: { op: { const: "add" } } },
      then: {
        required: ["title", "body"],
        properties: { title: { pattern: "\\S" }, body: { pattern: "\\S" } }
      }
    },
    run: notesStore
  },
  {
    name: "wiki_lookup",
    description: "Получить краткую справку по термину из русской Википедии (с оффлайн-фолбэком)",
    inputSchema: {
      type: "object",
      properties: { query: { type: "string" } },
      required: ["query"]
    },
    run: wikiLookup
  }
]
