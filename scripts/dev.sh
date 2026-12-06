#!/usr/bin/env bash
set -e
cd "$(dirname "$0")/.."

for tool in lein swipl node npm; do
    command -v "$tool" >/dev/null || { echo "Missing command: $tool" >&2; exit 1; }
done

mode=$(swipl -q -s bot/llm.pl -g "llm:setting('LLM_MODE',mock,M),write(M),halt")
base=$(swipl -q -s bot/llm.pl -g "llm:setting('LLM_BASE_URL','http://localhost:1234/v1',B),write(B),halt")
if [[ $mode == live ]] && ! curl -fsS --max-time 5 "$base/models" >/dev/null; then
    echo "LM Studio is unavailable at $base. Use LLM_MODE=mock ./scripts/dev.sh or start LM Studio." >&2
    exit 1
fi

for dir in client mcp-server; do
    if [[ ! -d "$dir/node_modules" ]]; then
        (cd "$dir" && npm install --no-package-lock)
    fi
done
(
    cd mcp-server
    for src in src/*.ts; do
        js="dist/$(basename "$src" .ts).js"
        if [[ ! -f "$js" || "$src" -nt "$js" || tsconfig.json -nt "$js" || package.json -nt "$js" ]]; then
            npm run build
            break
        fi
    done
)

set -m
pids=()
stop() {
    for pid in "${pids[@]}"; do
        kill -TERM -- "-$pid" 2>/dev/null || true
        kill -CONT -- "-$pid" 2>/dev/null || true
    done
    wait || true
}
trap stop EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

(cd server && exec lein run) </dev/null &
pids+=("$!")
(cd client && exec npm run dev -- --strictPort) </dev/null &
pids+=("$!")
swipl -q -s bot/main.pl -g run_bot -t halt </dev/null &
pids+=("$!")
echo "UI http://localhost:5173 | WS ws://localhost:8080/ws | LLM $mode"
while true; do
    for pid in "${pids[@]}"; do
        kill -0 "$pid" 2>/dev/null || { echo "CoDoc process exited: $pid" >&2; exit 1; }
    done
    sleep 1
done
