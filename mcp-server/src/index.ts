import { createInterface } from "node:readline"

type Id = string | number | null

const ping = {
  name: "ping",
  description: "Check that the server responds",
  inputSchema: { type: "object", properties: {}, additionalProperties: false }
}

function isObject(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value)
}

function error(id: Id, code: number, message: string) {
  return { jsonrpc: "2.0", id, error: { code, message } }
}

function handle(line: string) {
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
      result = { tools: [ping] }
      break
    case "tools/call":
      if (!isObject(params) || params.name !== ping.name) {
        return error(id, -32602, "Unknown tool")
      }
      if (params.arguments !== undefined &&
          (!isObject(params.arguments) || Object.keys(params.arguments).length > 0)) {
        return error(id, -32602, "ping takes no arguments")
      }
      result = { content: [{ type: "text", text: JSON.stringify({ pong: true }) }] }
      break
    default:
      return error(id, -32601, "Method not found")
  }
  return { jsonrpc: "2.0", id, result }
}

const input = createInterface({ input: process.stdin, crlfDelay: Infinity })
for await (const line of input) {
  const response = handle(line)
  if (response) process.stdout.write(JSON.stringify(response) + "\n")
}
