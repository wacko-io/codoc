// smoke-тест mcp-сервера: запускает dist/index.js по stdio и проверяет все 5 инструментов
import assert from "node:assert/strict"
import { spawn } from "node:child_process"
import { createInterface } from "node:readline"
import { fileURLToPath } from "node:url"

interface JsonRpcResponse {
  jsonrpc: string
  id: number | string | null
  result?: Record<string, unknown>
  error?: { code: number; message: string }
}

const serverScript = fileURLToPath(new URL("./index.js", import.meta.url))
const child = spawn(process.execPath, [serverScript], {
  stdio: ["pipe", "pipe", "inherit"]
})

const lines = createInterface({ input: child.stdout, crlfDelay: Infinity })
const lineIterator = lines[Symbol.asyncIterator]()
let nextId = 1

// отправляет один json-rpc запрос в stdin сервера и проверяет ответ из stdout
async function rpcCall(method: string, params?: Record<string, unknown>): Promise<JsonRpcResponse> {
  const id = nextId++
  const payload = params ? { jsonrpc: "2.0", id, method, params } : { jsonrpc: "2.0", id, method }
  child.stdin.write(JSON.stringify(payload) + "\n")

  const next = await lineIterator.next()
  assert.ok(!next.done, `MCP server closed stdout before replying to ${method}`)

  const parsed = JSON.parse(next.value) as JsonRpcResponse
  assert.equal(parsed.jsonrpc, "2.0")
  assert.equal(parsed.id, id)
  assert.equal(parsed.error, undefined, `Unexpected RPC error for ${method}: ${JSON.stringify(parsed.error)}`)
  return parsed
}

// достаёт json-объект результата из mcp-обёртки content[0].text
function parseToolPayload(response: JsonRpcResponse): Record<string, unknown> {
  const result = response.result as { content?: Array<{ type: string; text: string }> } | undefined
  assert.ok(result && Array.isArray(result.content) && result.content.length > 0, "Missing tool content")
  assert.equal(result.content[0].type, "text")
  return JSON.parse(result.content[0].text) as Record<string, unknown>
}

async function main() {
  try {
    // 1. initialize + notifications/initialized
    const init = await rpcCall("initialize", { protocolVersion: "2024-11-05", clientInfo: { name: "smoke" } })
    assert.equal(init.result?.protocolVersion, "2024-11-05")
    child.stdin.write(JSON.stringify({ jsonrpc: "2.0", method: "notifications/initialized" }) + "\n")

    // 2. tools/list
    const listed = await rpcCall("tools/list")
    const listedTools = (listed.result?.tools as Array<{ name: string }>) ?? []
    const names = listedTools.map(tool => tool.name)
    for (const expected of ["doc_stats", "get_template", "check_structure", "notes_store", "wiki_lookup"]) {
      assert.ok(names.includes(expected), `Tool ${expected} missing from tools/list`)
    }

    // 3. doc_stats
    const stats = parseToolPayload(
      await rpcCall("tools/call", {
        name: "doc_stats",
        arguments: {
          blocks: [
            { kind: "heading", text: "Введение в codoc" },
            { kind: "paragraph", text: "Совместный редактор документов на Clojure STM." }
          ]
        }
      })
    )
    assert.equal(stats.totalBlocks, 2)
    assert.equal(stats.headings, 1)
    assert.equal(stats.paragraphs, 1)
    assert.ok(typeof stats.words === "number" && stats.words > 0)

    // 4. get_template
    const tpl = parseToolPayload(
      await rpcCall("tools/call", { name: "get_template", arguments: { name: "report" } })
    )
    assert.equal(tpl.name, "report")
    assert.ok(Array.isArray(tpl.blocks) && tpl.blocks.length >= 3)

    // 5. check_structure
    const lint = parseToolPayload(
      await rpcCall("tools/call", {
        name: "check_structure",
        arguments: {
          blocks: [
            { kind: "heading", text: "Заголовок 1" },
            { kind: "heading", text: "Заголовок 2" },
            { kind: "paragraph", text: "   " }
          ]
        }
      })
    )
    assert.equal(lint.ok, false)
    assert.ok(Array.isArray(lint.issues) && lint.issues.length >= 2)

    // 6. notes_store (read-only list & search so notes.json stays untouched)
    const allNotes = parseToolPayload(
      await rpcCall("tools/call", { name: "notes_store", arguments: { op: "list" } })
    )
    assert.equal(allNotes.ok, true)
    assert.ok(Array.isArray(allNotes.notes) && allNotes.notes.length >= 1)

    const foundNotes = parseToolPayload(
      await rpcCall("tools/call", { name: "notes_store", arguments: { op: "search", query: "STM" } })
    )
    assert.equal(foundNotes.ok, true)
    assert.ok(Array.isArray(foundNotes.notes) && foundNotes.notes.length >= 1)

    // 7. wiki_lookup (validates both online and offline fallback contract)
    const wiki = parseToolPayload(
      await rpcCall("tools/call", { name: "wiki_lookup", arguments: { query: "Clojure" } })
    )
    assert.equal(typeof wiki.ok, "boolean")
    if (wiki.ok) {
      assert.equal(typeof wiki.title, "string")
      assert.equal(typeof wiki.extract, "string")
      assert.equal(typeof wiki.url, "string")
    } else {
      assert.equal(typeof wiki.reason, "string")
      assert.equal(wiki.query, "Clojure")
    }

    console.log(
      `MCP smoke test passed (${names.length} tools verified, wiki_lookup=${wiki.ok ? "online" : "offline-fallback"})`
    )
  } finally {
    lines.close()
    child.stdin.end()
  }

  const exitCode = await new Promise<number | null>(resolve => child.once("exit", resolve))
  assert.equal(exitCode, 0, `MCP server exited with code ${exitCode}`)
}

main().catch(failure => {
  console.error("MCP smoke test failed:", failure)
  child.kill()
  process.exit(1)
})