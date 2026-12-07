// точка входа mcp-сервера: цикл json-rpc 2.0 по stdio для initialize, tools/list и tools/call
import { createInterface } from "node:readline"
import { InvalidToolArguments, isObject, tools } from "./tools.js"

type Id = string | number | null

// формирует стандартный объект ошибки json-rpc 2.0
function error(id: Id, code: number, message: string) {
  return { jsonrpc: "2.0", id, error: { code, message } }
}

// поиск и запуск инструмента по имени с обёрткой результата в формат mcp content
async function callTool(id: Id, params: unknown) {
  if (!isObject(params)) return error(id, -32602, "Invalid tool call params")

  const tool = tools.find(({ name }) => name === params.name)
  if (!tool) return error(id, -32602, "Unknown tool")

  const args = params.arguments === undefined ? {} : params.arguments
  if (!isObject(args)) return error(id, -32602, "Tool arguments must be an object")

  try {
    const data = await tool.run(args)
    return {
      jsonrpc: "2.0",
      id,
      result: { content: [{ type: "text", text: JSON.stringify(data) }] }
    }
  } catch (failure) {
    if (failure instanceof InvalidToolArguments) return error(id, -32602, failure.message)
    console.error(`Tool ${tool.name} failed:`, failure)
    return error(id, -32603, "Tool execution failed")
  }
}

// диспетчер json-rpc 2.0 методов: initialize, tools/list, tools/call
async function handle(line: string) {
  let request: unknown
  try {
    request = JSON.parse(line)
  } catch {
    return error(null, -32700, "Parse error")
  }

  if (!isObject(request) || request.jsonrpc !== "2.0" || typeof request.method !== "string") {
    return error(null, -32600, "Invalid request")
  }

  const { id, method, params } = request
  if (id === undefined) return
  if (typeof id !== "string" && typeof id !== "number" && id !== null) {
    return error(null, -32600, "Invalid request id")
  }

  let result
  switch (method) {
    case "initialize":
      result = {
        protocolVersion: "2024-11-05",
        serverInfo: { name: "codoc-mcp", version: "1.0.0" },
        capabilities: { tools: {} }
      }
      break
    case "tools/list":
      result = { tools: tools.map(({ name, description, inputSchema }) => ({ name, description, inputSchema })) }
      break
    case "tools/call":
      return callTool(id, params)
    default:
      return error(id, -32601, "Method not found")
  }
  return { jsonrpc: "2.0", id, result }
}

// протокол mcp over stdio: один json-rpc объект на строку в stdout, логи строго в stderr
const input = createInterface({ input: process.stdin, crlfDelay: Infinity })
for await (const line of input) {
  const response = await handle(line)
  if (response) process.stdout.write(JSON.stringify(response) + "\n")
}
