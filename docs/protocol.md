# Спецификация протокола codoc

Единый контракт взаимодействия между сервером (`server/`), веб-клиентом (`client/`), Prolog-ботом (`bot/`), LM Studio и MCP-сервером (`mcp-server/`).

---

## 1. WebSocket-подключение

- **URL:** `ws://localhost:8080/ws` (порт настраивается через переменную `PORT`, по умолчанию `8080`).
- **HTTP-эндпоинты для работы с документом отсутствуют:** любой запрос не на `/ws` возвращает `404 Use WebSocket /ws`.
- При открытии соединения (`on-open`) сервер автоматически регистрирует сокет как `"Гость-N"` (`role: "human"`) и отправляет ему актуальный `state_sync`. Это позволяет подключаться напрямую консольным WS-клиентом (например `websocat`) без обязательного JSON `join`.

---

## 2. Канонические идиомы на естественном языке (13 команд)

Все мутации документа, запросы просмотра и сообщения чата выполняются через единый парсер идиом.

**Правила синтаксиса:**
- Индексация блоков **1-based** (`1..N`).
- Ключевые слова регистронезависимы, крайние пробелы обрезаются.
- Внутри строковых аргументов `"..."` поддерживаются escape-последовательности: `\"` → `"`, `\n` → перенос строки, `\\` → `\`.
- Для команды `разбить блок` позиция `K` отсчитывается в UTF-16 code units (`1 <= K < length`), что совпадает 1-в-1 между JS `selectionStart` и Java/Clojure `.substring`.

| # | Идиома | Действие |
| :-: | :--- | :--- |
| 1 | `показать документ` | Возвращает отправителю актуальный `state_sync`. |
| 2 | `добавить заголовок "<текст>"` | Добавляет блок `heading` в конец документа. |
| 3 | `добавить абзац "<текст>"` | Добавляет блок `paragraph` в конец документа. |
| 4 | `вставить заголовок после <N> "<текст>"` | Вставляет `heading` после блока `N` (`N = 0` - в начало). |
| 5 | `вставить абзац после <N> "<текст>"` | Вставляет `paragraph` после блока `N` (`N = 0` - в начало). |
| 6 | `изменить блок <N> на "<текст>"` | Заменяет текст блока `N`. |
| 7 | `сделать блок <N> заголовком` | Меняет тип блока `N` на `heading`. |
| 8 | `сделать блок <N> абзацем` | Меняет тип блока `N` на `paragraph`. |
| 9 | `разбить блок <N> на позиции <K>` | Разделяет блок `N` по индексу `K` на два абзаца. |
| 10 | `переместить блок <N> на <M>` | Переносит блок с позиции `N` на позицию `M`. |
| 11 | `удалить блок <N>` | Удаляет блок `N` и перенумеровывает оставшиеся (`1..N-1`). |
| 12 | `сказать "<текст>"` | Отправляет сообщение в общий чат (упоминание `@bot` триггерит бота). |
| 13 | `отменить` | Откатывает документ к предыдущему снимку из STM-истории (стек последних 20 состояний). |

---

## 3. Схемы WebSocket-сообщений

### 3.1. Client → Server

1. **Идентификация пользователя (опционально для plain-text клиентов):**
   ```json
   {"type": "join", "user": "Матвеев", "role": "human"}
   ```
   *(Бот передаёт `"user": "bot"`, `"role": "bot"`.)*

2. **Выполнение идиомы:**
   ```json
   {"type": "idiom", "text": "добавить заголовок \"Введение\""}
   ```
   *(Если приходит строка не в формате JSON - не начинается с `{` - сервер трактует её напрямую как `{"type": "idiom", "text": "<raw>"}`.)*

3. **Статус бота (принимается только от клиента с `role == "bot"`):**
   ```json
   {"type": "bot_status", "status": "thinking", "detail": "Вызываю MCP: doc_stats"}
   ```
   Допустимые значения `status`: `"thinking" | "editing" | "idle"`.

### 3.2. Server → Client(s)

1. **`state_sync`** - отправляется подключившемуся клиенту, на `показать документ` и рассылается всем после любой успешной мутации документа или смены списка пользователей:
   ```json
   {
     "type": "state_sync",
     "version": 3,
     "blocks": [
       {"id": 1, "kind": "heading", "text": "Введение"},
       {"id": 2, "kind": "paragraph", "text": "Первый абзац текста."}
     ],
     "users": [
       {"name": "Матвеев", "role": "human"},
       {"name": "bot", "role": "bot"}
     ],
     "messages": [
       {"id": 1, "user": "Матвеев", "role": "human", "text": "Привет", "ts": "2026-11-28T12:00:00Z"}
     ],
     "last_change": {
       "user": "Матвеев",
       "idiom": "добавить заголовок \"Введение\"",
       "affected_indices": [1]
     }
   }
   ```
   *(Если изменений ещё не было, `last_change` равен `null`.)*

2. **`chat_event`** - рассылается всем на идиому `сказать "..."`:
   ```json
   {
     "type": "chat_event",
     "message": {
       "id": 2,
       "user": "Матвеев",
       "role": "human",
       "text": "@bot посчитай статистику",
       "ts": "2026-11-28T12:01:00Z"
     }
   }
   ```

3. **`bot_status_event`** - рассылается всем при смене статуса бота:
   ```json
   {"type": "bot_status_event", "status": "editing", "detail": "Строю A*-план правок..."}
   ```

4. **`error`** - отправляется только автору ошибочной команды:
   ```json
   {"type": "error", "message": "Блок #9 не существует"}
   ```

---

## 4. Контракт LLM Structured JSON (Prolog Bot ↔ LM Studio)

- **Endpoint:** `POST ${LLM_BASE_URL}/chat/completions` (по умолчанию `http://localhost:1234/v1/chat/completions`, модель по умолчанию - загруженная `qwen2.5-coder-14b` из `/v1/models`).
- **Важно для LM Studio:** использовать строго `response_format.type = "json_schema"` с `"strict": true`. Значение `"json_object"` в LM Studio не поддерживается и возвращает `400 Bad Request`.

### JSON Schema ответа модели

```json
{
  "type": "json_schema",
  "json_schema": {
    "name": "codoc_bot_decision",
    "strict": true,
    "schema": {
      "type": "object",
      "properties": {
        "action": { "type": "string", "enum": ["call_tool", "respond"] },
        "tool": { "type": "string" },
        "arguments_json": { "type": "string" },
        "reply": { "type": "string" },
        "modify_document": { "type": "boolean" },
        "target_blocks": {
          "type": "array",
          "items": {
            "type": "object",
            "properties": {
              "kind": { "type": "string", "enum": ["heading", "paragraph"] },
              "text": { "type": "string" }
            },
            "required": ["kind", "text"],
            "additionalProperties": false
          }
        }
      },
      "required": ["action", "tool", "arguments_json", "reply", "modify_document", "target_blocks"],
      "additionalProperties": false
    }
  }
}
```

### Семантика полей
- `action = "call_tool"`: бот парсит строку `arguments_json` (например `"{}"` или `"{\"name\":\"report\"}"`) и вызывает инструмент `tool` через MCP. Для `doc_stats` и `check_structure` бот автоматически подставляет в аргументы актуальный массив `blocks` из базы фактов `kb.pl`.
- `action = "respond"` и `modify_document = false`: бот отправляет `reply` в чат без изменения документа.
- `action = "respond"` и `modify_document = true`: бот передаёт `(current_blocks из kb.pl, target_blocks)` в A\*-планировщик (`planner.pl`), пошагово отправляет найденные идиомы серверу и публикует `reply` в чат.
- Максимум 3 шага `call_tool` на один запрос `@bot`.

---

## 5. Контракт MCP-сервера (`mcp-server/`)

Транспорт: **JSON-RPC 2.0 over stdio** (1 JSON-объект на строку; все диагностические логи пишутся строго в `stderr`).  
Методы: `initialize`, `notifications/initialized`, `tools/list`, `tools/call`.

| Инструмент | Входные аргументы (`arguments`) | Выходные поля (JSON в `content[0].text`) |
| :--- | :--- | :--- |
| `doc_stats` | `{ "blocks": [{ "kind", "text" }] }` | `{ totalBlocks, headings, paragraphs, words, chars, readingTimeMin }` |
| `get_template` | `{ "name": "report" \| "notes" \| "plan" \| "readme" }` | `{ name, blocks: [{ kind, text }] }` |
| `check_structure` | `{ "blocks": [{ "kind", "text" }] }` | `{ ok: boolean, issues: [{ blockIndex, code, message }] }` |
| `notes_store` | `{ "op": "list" \| "search" \| "add", "query"?, "title"?, "body"? }` | `{ ok: boolean, notes: [{ id, title, body }] }` |
| `wiki_lookup` | `{ "query": string }` | `{ ok: true, title, extract, url }` или `{ ok: false, reason, query }` |