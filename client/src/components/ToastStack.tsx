import { useEffect, useRef } from "react"

export type ToastTone = "danger" | "success" | "info"

export interface ToastItem {
  readonly id: number
  readonly tone: ToastTone
  readonly text: string
}

interface ToastStackProps {
  readonly toasts: readonly ToastItem[]
  readonly suppressed: boolean
  readonly onDismiss: (id: number) => void
}

interface ToastCardProps {
  readonly toast: ToastItem
  readonly onDismiss: (id: number) => void
}

const AUTO_DISMISS_MS = 4000

type AriaNotifyDocument = Document & {
  ariaNotify?: (announcement: string) => void
}

function announceToast(text: string): void {
  const doc = document as AriaNotifyDocument
  if (typeof doc.ariaNotify === "function") {
    try {
      doc.ariaNotify(text)
    } catch {
      // Fallback live region handles announcement
    }
  }
}

function ToastCard({ toast, onDismiss }: ToastCardProps) {
  const timerRef = useRef<ReturnType<typeof setTimeout> | null>(null)
  const pausedRef = useRef(false)

  function clearTimer() {
    if (timerRef.current !== null) {
      clearTimeout(timerRef.current)
      timerRef.current = null
    }
  }

  function scheduleDismiss() {
    clearTimer()
    if (pausedRef.current) return
    timerRef.current = setTimeout(() => {
      timerRef.current = null
      onDismiss(toast.id)
    }, AUTO_DISMISS_MS)
  }

  useEffect(() => {
    announceToast(toast.text)
    scheduleDismiss()
    return clearTimer
  }, [toast.id, toast.text])

  function handleFocusCapture() {
    pausedRef.current = true
    clearTimer()
  }

  function handleBlurCapture() {
    pausedRef.current = false
    scheduleDismiss()
  }

  return (
    <div
      className={`toast-card toast-card--${toast.tone}`}
      onFocusCapture={handleFocusCapture}
      onBlurCapture={handleBlurCapture}
    >
      <span className="toast-text">{toast.text}</span>
      <button
        type="button"
        className="toast-close"
        onClick={() => onDismiss(toast.id)}
        aria-label="Закрыть уведомление"
      >
        ×
      </button>
    </div>
  )
}

export function ToastStack({ toasts, suppressed, onDismiss }: ToastStackProps) {
  const regionRef = useRef<HTMLDivElement>(null)
  const visibleToasts = suppressed ? [] : toasts
  const hasVisible = visibleToasts.length > 0
  const latestText = visibleToasts[visibleToasts.length - 1]?.text ?? ""

  useEffect(() => {
    const region = regionRef.current
    if (!region || typeof region.showPopover !== "function") return

    try {
      if (hasVisible && !region.matches(":popover-open")) {
        region.showPopover()
      } else if (!hasVisible && region.matches(":popover-open")) {
        region.hidePopover()
      }
    } catch {
      // Ignore unsupported popover state transitions
    }
  }, [hasVisible])

  return (
    <>
      <div className="sr-only" aria-live="polite" aria-atomic="true">
        {latestText}
      </div>

      <div
        ref={regionRef}
        id="codoc-toast-region"
        {...({ popover: "manual" } as Record<string, string>)}
        className="toast-region"
        role="region"
        aria-label="Уведомления"
      >
        {visibleToasts.map(toast => (
          <ToastCard key={toast.id} toast={toast} onDismiss={onDismiss} />
        ))}
      </div>
    </>
  )
}