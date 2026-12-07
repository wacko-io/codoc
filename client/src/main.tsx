// точка входа react-приложения: подключение дизайн-токенов, стилей и монтирование App
import { StrictMode } from "react"
import { createRoot } from "react-dom/client"
import "./styles/tokens.css"
import "./styles/global.css"
import { App } from "./App"

const rootElement = document.getElementById("root")

if (!rootElement) {
  throw new Error("Root container #root not found")
}

createRoot(rootElement).render(
  <StrictMode>
    <App />
  </StrictMode>
)