import AirlockCore
import SwiftUI

/// A setting that search can find and a link can land on (card Settings 3).
///
/// Each case is one row on one page: its title as search shows it, the words
/// somebody might type for it, and the page it lives on. The row itself wears
/// `.settingsAnchor(_:)`, which is what the page scrolls to and lights up.
///
/// A row that is not on screen when the link lands (a section that only shows
/// in some states) still opens the right page; it just has nothing to scroll
/// to.
enum SettingsAnchor: String, CaseIterable, Identifiable {
    // General
    case launchAtLogin, appLanguage, displays, hidesWhenIdle, sounds, openOnHover, trackpadFeedback
    case openPanelShortcut, keyboardShortcuts
    case version, updates, help, crashReports, usageCounts, diagnostics
    case saveSettings, loadSettings, resetSettings, removeAirlock
    // Add-ons
    case addOns
    // The notch
    case surface, panelWidth, textSize, usageLimits, batteryPercentage
    case widgets, reactiveWave, perAppVolume
    case keepAwakeAgents, keepAwakeCutoff, keepAwakeScreen, keepAwakeShortcut
    case windowLayouts, windowLayoutShortcuts
    case agentsSwitch, calendars, shelf
    // Voice
    case holdToDictate, microphoneInput, language, callNotes, callLanguages, pastCalls, notesOnline,
         tellVoicesApart, rememberVoices, ownClaudeKey, cleanup, pauseMusic, tapToLock, pastDictations,
         sayPunctuation, scratchThat, savedTexts, notesStartSound, notesStopKey
    // Words
    case knownWords, learnFromFixes
    // Clipboard
    case clipboardHistory, neverRecorded, clipboardShortcut, autoPaste, clipboardPause, forgetOldCopies
    // Agents
    case agentConnections, gateHotkey, promptSound, usageWarning, givingUp, rules
    // Permissions
    case permissionCalendar, permissionMicrophone, permissionInputMonitoring
    case permissionAccessibility, permissionScreenAudio, permissionAutomation
    // Plans
    case plans, licenceKey, checkPlan

    var id: String { rawValue }

    var pane: SettingsPane {
        switch self {
        case .launchAtLogin, .appLanguage, .displays, .hidesWhenIdle, .sounds, .openOnHover, .trackpadFeedback,
             .openPanelShortcut, .keyboardShortcuts,
             .version, .updates, .help, .crashReports, .usageCounts, .diagnostics,
             .saveSettings, .loadSettings, .resetSettings, .removeAirlock: return .general
        case .addOns, .shelf: return .tray
        case .surface, .panelWidth, .textSize, .usageLimits, .batteryPercentage,
             .widgets, .reactiveWave, .perAppVolume,
             .keepAwakeAgents, .keepAwakeCutoff, .keepAwakeScreen, .keepAwakeShortcut,
             .calendars: return .appearance
        case .windowLayouts, .windowLayoutShortcuts: return .windowLayouts
        case .agentsSwitch: return .agents
        case .callNotes, .callLanguages, .pastCalls, .notesOnline, .tellVoicesApart, .rememberVoices, .ownClaudeKey,
             .notesStartSound, .notesStopKey:
            return .callNotes
        case .holdToDictate, .microphoneInput, .language, .cleanup, .pauseMusic, .tapToLock, .pastDictations,
             .sayPunctuation, .scratchThat, .savedTexts: return .voice
        case .knownWords, .learnFromFixes: return .words
        case .clipboardHistory, .neverRecorded, .clipboardShortcut, .autoPaste, .clipboardPause,
             .forgetOldCopies: return .clipboard
        case .agentConnections, .gateHotkey, .promptSound, .usageWarning, .givingUp, .rules: return .agents
        case .permissionCalendar, .permissionMicrophone, .permissionInputMonitoring,
             .permissionAccessibility, .permissionScreenAudio, .permissionAutomation: return .permissions
        case .plans, .licenceKey, .checkPlan: return .license
        }
    }

    var title: String {
        switch self {
        case .launchAtLogin: return String(localized: "Launch at login")
        case .addOns: return String(localized: "Add-ons")
        case .appLanguage: return String(localized: "Airlock's language")
        case .sounds: return String(localized: "Sounds")
        case .displays: return String(localized: "Show on the main display")
        case .hidesWhenIdle: return String(localized: "Only show the notch when something's happening")
        case .openOnHover: return String(localized: "Open on hover")
        case .trackpadFeedback: return String(localized: "Trackpad feedback")
        case .version: return String(localized: "Version")
        case .help: return String(localized: "Help")
        case .openPanelShortcut: return String(localized: "Open Airlock with a shortcut")
        case .keyboardShortcuts: return String(localized: "Every Airlock shortcut")
        case .updates: return String(localized: "Check for updates automatically")
        case .crashReports: return String(localized: "Send crash reports")
        case .usageCounts: return String(localized: "Share usage counts")
        case .diagnostics: return String(localized: "Health and diagnostics")
        case .saveSettings: return String(localized: "Save settings to a file")
        case .loadSettings: return String(localized: "Load settings from a file")
        case .resetSettings: return String(localized: "Reset settings")
        case .removeAirlock: return String(localized: "Remove Airlock from this Mac")
        case .surface: return String(localized: "Background")
        case .panelWidth: return String(localized: "How wide the open notch is")
        case .textSize: return String(localized: "Text size")
        case .usageLimits: return String(localized: "Claude usage limits")
        case .batteryPercentage: return String(localized: "Battery percentage")
        case .widgets: return String(localized: "What shows when it's open")
        case .reactiveWave: return String(localized: "Wave follows the audio")
        case .perAppVolume: return String(localized: "Per-app volume")
        case .keepAwakeAgents: return String(localized: "Keep awake while an agent is working")
        case .keepAwakeCutoff: return String(localized: "Keep awake: stop on battery")
        case .keepAwakeScreen: return String(localized: "Keep awake: let the screen turn off")
        case .keepAwakeShortcut: return String(localized: "Keep awake: keyboard shortcut")
        case .agentsSwitch: return String(localized: "AI agents")
        case .calendars: return String(localized: "Calendars")
        case .windowLayouts: return String(localized: "Drag a window to the notch")
        case .windowLayoutShortcuts: return String(localized: "Window layouts: keyboard shortcuts")
        case .shelf: return String(localized: "Shelf")
        case .holdToDictate: return String(localized: "Hold a key to dictate")
        case .microphoneInput: return String(localized: "Microphone")
        case .language: return String(localized: "Language")
        case .callNotes: return String(localized: "Call notes")
        case .callLanguages: return String(localized: "Language on calls")
        case .pastCalls: return String(localized: "Past calls")
        case .notesStartSound: return String(localized: "Play a sound when notes start")
        case .notesStopKey: return String(localized: "Shortcut to stop notes")
        case .notesOnline: return String(localized: "Write notes online")
        case .tellVoicesApart: return String(localized: "Tell voices apart")
        case .rememberVoices: return String(localized: "Remember voices")
        case .knownWords: return String(localized: "Words to know")
        case .ownClaudeKey: return String(localized: "Your own Claude key")
        case .cleanup: return String(localized: "Tidy up what I said")
        case .pauseMusic: return String(localized: "Pause music while speaking")
        case .tapToLock: return String(localized: "Tap the key to start and stop")
        case .pastDictations: return String(localized: "Past dictations")
        case .sayPunctuation: return String(localized: "Say punctuation")
        case .scratchThat: return String(localized: "“Scratch that”")
        case .savedTexts: return String(localized: "Saved texts")
        case .learnFromFixes: return String(localized: "Learn from my fixes")
        case .clipboardHistory: return String(localized: "Clipboard history")
        case .neverRecorded: return String(localized: "What it never remembers")
        case .clipboardShortcut: return String(localized: "Clipboard shortcut")
        case .autoPaste: return String(localized: "Paste automatically")
        case .clipboardPause: return String(localized: "Pause clipboard history")
        case .forgetOldCopies: return String(localized: "Forget old copies")
        case .agentConnections: return String(localized: "Connect or disconnect an agent")
        case .gateHotkey: return String(localized: "Answer with a shortcut")
        case .promptSound: return String(localized: "Play a sound when a request arrives")
        case .usageWarning: return String(localized: "Warn near Claude's usage limit")
        case .givingUp: return String(localized: "Hand the question back")
        case .rules: return String(localized: "Rules")
        case .permissionCalendar: return String(localized: "Calendar access")
        case .permissionMicrophone: return String(localized: "Microphone access")
        case .permissionInputMonitoring: return String(localized: "Input Monitoring")
        case .permissionAccessibility: return String(localized: "Accessibility")
        case .permissionScreenAudio: return String(localized: "Screen & System Audio Recording")
        case .permissionAutomation: return String(localized: "Automation")
        case .plans: return String(localized: "Plans")
        case .licenceKey: return String(localized: "Licence key")
        case .checkPlan: return String(localized: "Check my plan now")
        }
    }

    /// The words somebody might type instead of the title.
    var keywords: [String] {
        switch self {
        case .launchAtLogin: return ["startup", "login", "start", "open"]
        case .addOns: return ["add-ons", "addons", "features", "add", "remove", "extensions", "plugins",
                              "turn on", "turn off", "complementos", "funciones", "añadir", "quitar"]
        case .appLanguage: return ["language", "spanish", "english", "idioma", "español", "inglés", "translate",
                                   "traducir"]
        case .sounds: return ["sound", "audio", "chime", "alert", "mute", "quiet", "volume"]
        case .displays: return ["display", "monitor", "screen", "external", "lid", "main", "full screen",
                                "fullscreen", "menu bar"]
        case .hidesWhenIdle: return ["menu bar", "hide", "hidden", "idle", "auto-hide", "external", "monitor"]
        case .openOnHover: return ["hover", "peek", "pointer", "mouse", "cursor", "rest", "open", "notch"]
        case .trackpadFeedback: return ["trackpad", "haptic", "haptics", "vibration", "tap", "touch", "feel"]
        case .version: return ["version", "about", "build", "number", "release"]
        case .help: return ["help", "support", "contact", "email", "mail", "question", "problem", "bug",
                            "feedback", "refund"]
        case .openPanelShortcut: return ["shortcut", "hotkey", "key", "keyboard", "open", "notch", "panel"]
        case .keyboardShortcuts: return ["shortcuts", "keys", "keyboard", "hotkeys", "list", "all"]
        case .updates: return ["update", "version", "new"]
        case .crashReports: return ["crash", "report", "sentry", "privacy", "bug", "crashed"]
        case .usageCounts: return ["usage", "counts", "analytics", "statistics", "stats", "tracking",
                                   "privacy", "posthog", "share", "data"]
        case .diagnostics: return ["log", "report", "debug", "problem", "health"]
        case .saveSettings: return ["export", "backup", "move", "new mac", "another mac", "transfer", "copy", "save"]
        case .loadSettings: return ["import", "restore", "move", "new mac", "another mac", "transfer", "load", "open"]
        case .resetSettings: return ["reset", "defaults", "factory", "start over", "restore", "clear"]
        case .removeAirlock: return ["uninstall", "remove", "delete", "trash", "leave", "disconnect", "clean"]
        case .surface: return ["background", "glass", "dark", "look", "colour", "color", "theme", "dark mode",
                               "light", "appearance"]
        case .panelWidth: return ["width", "size", "wide", "narrow"]
        case .textSize: return ["font", "bigger", "larger", "smaller", "zoom", "read"]
        case .usageLimits: return ["usage", "limits", "rate", "hours", "weekly", "agents", "claude", "anthropic", "sign-in", "privacy"]
        case .batteryPercentage: return ["battery", "percent", "top bar"]
        case .widgets: return ["widget", "media", "music", "spotify", "calendar", "system", "cpu",
                               "memory", "repository", "git", "show", "hide"]
        case .reactiveWave: return ["wave", "bars", "audio", "music", "animation"]
        case .perAppVolume: return ["volume", "mixer", "sound", "app", "loud", "quiet"]
        case .keepAwakeAgents: return ["awake", "sleep", "agent", "claude", "codex", "working", "caffeinate"]
        case .keepAwakeCutoff: return ["awake", "sleep", "battery", "caffeinate", "cutoff"]
        case .keepAwakeScreen: return ["awake", "sleep", "screen", "display", "dark"]
        case .keepAwakeShortcut: return ["awake", "sleep", "shortcut", "hotkey", "key"]
        case .agentsSwitch: return ["agents", "claude", "codex", "developer", "hooks", "connect"]
        case .calendars: return ["calendar", "events", "meetings"]
        case .windowLayouts: return ["window", "layout", "tile", "tiling", "snap", "half", "third", "split", "resize", "arrange"]
        case .windowLayoutShortcuts: return ["window", "layout", "tile", "snap", "shortcut", "hotkey", "key"]
        case .shelf: return ["shelf", "tray", "files", "drop", "folder"]
        case .holdToDictate: return ["dictation", "dictate", "voice", "speech", "talk", "hold", "key"]
        case .microphoneInput: return ["microphone", "mic", "input", "device", "headset"]
        case .language: return ["language", "spanish", "english", "speak"]
        case .callNotes: return ["calls", "meetings", "notes", "transcript", "teams", "facetime", "minutes",
                                 "record"]
        case .callLanguages: return ["language", "calls", "meetings", "notes", "spanish", "english"]
        case .pastCalls: return ["past", "calls", "meetings", "transcript", "history", "open"]
        case .notesStartSound: return ["sound", "chime", "recording", "listening", "start", "notes", "alert"]
        case .notesStopKey: return ["shortcut", "keyboard", "key", "stop", "skip", "notes", "hotkey"]
        case .notesOnline: return ["online", "cloud", "internet", "server", "gemini", "better", "notes",
                                   "meetings", "calls", "summary"]
        case .tellVoicesApart: return ["voices", "speakers", "people", "person", "who said", "who spoke",
                                       "participants", "diarization", "meetings", "calls"]
        case .rememberVoices: return ["remember", "voices", "voice print", "names", "people", "forget",
                                      "speakers", "meetings", "calls"]
        case .knownWords: return ["words", "names", "spelling", "vocabulary", "transcript", "meetings", "calls",
                                  "dictation", "jargon", "always write", "replace"]
        case .ownClaudeKey: return ["claude", "anthropic", "api", "key", "sonnet", "model", "better", "notes",
                                    "to-dos", "meetings", "calls"]
        case .cleanup: return ["cleanup", "punctuation", "filler", "tidy"]
        case .pauseMusic: return ["music", "pause", "speaking"]
        case .tapToLock: return ["tap", "toggle", "lock", "hands-free", "start", "stop", "dictation", "key"]
        case .pastDictations: return ["history", "dictations", "past", "delete", "clear", "again", "dictation"]
        case .sayPunctuation: return ["punctuation", "comma", "full stop", "period", "new line", "paragraph",
                                      "spoken", "commands", "dictation"]
        case .scratchThat: return ["scratch", "undo", "delete", "take back", "spoken", "commands", "dictation"]
        case .savedTexts: return ["saved", "texts", "snippets", "text replacement", "expand", "spoken",
                                  "commands", "dictation"]
        case .learnFromFixes: return ["learn", "fix", "correction", "remember", "words", "dictation"]
        case .clipboardHistory: return ["clipboard", "history", "copy", "paste", "delete", "clear"]
        case .neverRecorded: return ["password", "ignore", "private", "skip", "clipboard"]
        case .clipboardShortcut: return ["shortcut", "hotkey", "clipboard", "key"]
        case .autoPaste: return ["paste", "clipboard"]
        case .clipboardPause: return ["pause", "privacy", "private", "stop", "clipboard", "history", "resume"]
        case .forgetOldCopies: return ["forget", "delete", "older", "old", "auto-delete", "autodelete", "days",
                                       "privacy", "clipboard", "history"]
        case .agentConnections: return ["disconnect", "connect", "uninstall", "remove", "hooks", "claude",
                                        "codex", "agents"]
        case .gateHotkey: return ["approve", "allow", "shortcut", "hotkey", "request", "key", "answer"]
        case .promptSound: return ["sound", "alert", "notification", "request"]
        case .usageWarning: return ["usage", "limit", "warning", "rate", "weekly", "hours", "reset", "claude"]
        case .givingUp: return ["timeout", "giving up", "wait"]
        case .rules: return ["policy", "rules", "allow", "deny", "block"]
        case .permissionCalendar: return ["calendar", "permission", "privacy"]
        case .permissionMicrophone: return ["microphone", "mic", "permission", "privacy"]
        case .permissionInputMonitoring: return ["keyboard", "keys", "permission", "privacy", "input"]
        case .permissionAccessibility: return ["accessibility", "typing", "permission", "privacy"]
        case .permissionScreenAudio: return ["screen recording", "system audio", "other side", "call", "screenshot",
                                             "record", "permission", "privacy"]
        case .permissionAutomation: return ["automation", "apple events", "permission", "spotify", "music"]
        case .plans: return ["plan", "plans", "plus", "pro", "free", "upgrade", "price", "pricing", "buy",
                             "subscribe", "subscription", "monthly", "yearly", "cancel", "refund", "manage",
                             "account"]
        case .licenceKey: return ["license", "licence", "key", "subscription", "purchase", "buy", "trial", "account"]
        case .checkPlan: return ["check", "plan", "paid", "refresh", "subscription", "another mac"]
        }
    }

    /// The same in Spanish. Searched in every app language, like the English
    /// ones, so a word in either finds the row. Accents don't matter.
    var spanishKeywords: [String] {
        switch self {
        case .launchAtLogin: return ["inicio", "arrancar", "abrir", "sesion", "encender"]
        case .addOns: return ["complementos", "funciones", "anadir", "quitar", "extensiones"]
        case .appLanguage: return []
        case .sounds: return ["sonido", "audio", "aviso", "alerta", "silencio", "volumen"]
        case .displays: return ["pantalla", "monitor", "externa", "tapa", "principal", "pantalla completa",
                                "barra de menus"]
        case .hidesWhenIdle: return ["barra de menus", "ocultar", "esconder", "oculto", "monitor", "externa"]
        case .openOnHover: return ["pasar", "puntero", "raton", "cursor", "encima", "abrir", "notch"]
        case .trackpadFeedback: return ["trackpad", "haptica", "vibracion", "toque", "tacto"]
        case .version: return ["version", "acerca de", "numero", "compilacion"]
        case .help: return ["ayuda", "soporte", "contacto", "correo", "email", "pregunta", "problema", "error",
                            "reembolso"]
        case .openPanelShortcut: return ["atajo", "tecla", "teclado", "abrir", "notch", "panel"]
        case .keyboardShortcuts: return ["atajos", "teclas", "teclado", "lista", "todos"]
        case .updates: return ["actualizacion", "actualizar", "version", "nuevo"]
        case .crashReports: return ["fallo", "error", "informe", "privacidad", "cierre"]
        case .usageCounts: return ["uso", "estadisticas", "analitica", "privacidad", "compartir", "datos"]
        case .diagnostics: return ["registro", "informe", "diagnostico", "problema", "salud"]
        case .saveSettings: return ["exportar", "copia", "mover", "nuevo mac", "otro mac", "guardar", "ajustes"]
        case .loadSettings: return ["importar", "restaurar", "mover", "nuevo mac", "otro mac", "cargar", "ajustes"]
        case .resetSettings: return ["restablecer", "valores", "fabrica", "empezar", "borrar", "ajustes"]
        case .removeAirlock: return ["desinstalar", "quitar", "eliminar", "borrar", "papelera", "desconectar"]
        case .surface: return ["fondo", "cristal", "oscuro", "aspecto", "color", "tema", "modo oscuro", "claro"]
        case .panelWidth: return ["ancho", "anchura", "tamaño", "estrecho"]
        case .textSize: return ["letra", "fuente", "texto", "grande", "pequeño", "zoom", "leer"]
        case .usageLimits: return ["uso", "limites", "horas", "semanal", "agentes", "claude", "anthropic", "sesion", "privacidad"]
        case .batteryPercentage: return ["bateria", "porcentaje", "barra"]
        case .widgets: return ["widget", "musica", "calendario", "sistema", "memoria", "repositorio",
                               "mostrar", "ocultar"]
        case .reactiveWave: return ["onda", "barras", "audio", "musica", "animacion"]
        case .perAppVolume: return ["volumen", "mezclador", "sonido", "app", "alto", "bajo"]
        case .keepAwakeAgents: return ["despierto", "reposo", "dormir", "agente", "claude", "codex", "trabajando"]
        case .keepAwakeCutoff: return ["despierto", "reposo", "dormir", "bateria", "limite"]
        case .keepAwakeScreen: return ["despierto", "reposo", "pantalla", "apagar"]
        case .keepAwakeShortcut: return ["despierto", "reposo", "atajo", "tecla"]
        case .agentsSwitch: return ["agentes", "claude", "codex", "desarrollador", "conectar"]
        case .calendars: return ["calendario", "eventos", "reuniones"]
        case .windowLayouts: return ["ventana", "ventanas", "mosaico", "mitad", "tercio", "dividir", "organizar", "tamano"]
        case .windowLayoutShortcuts: return ["ventana", "ventanas", "mosaico", "atajo", "tecla"]
        case .shelf: return ["estante", "bandeja", "archivos", "soltar", "carpeta"]
        case .holdToDictate: return ["dictado", "dictar", "voz", "hablar", "mantener", "tecla"]
        case .microphoneInput: return ["microfono", "entrada", "dispositivo", "auriculares", "cascos"]
        case .language: return ["idioma", "español", "ingles", "hablar"]
        case .callNotes: return ["llamadas", "reuniones", "notas", "transcripcion", "acta", "grabar"]
        case .callLanguages: return ["idioma", "llamadas", "reuniones", "notas", "español", "ingles"]
        case .pastCalls: return ["anteriores", "llamadas", "reuniones", "transcripcion", "historial", "abrir"]
        case .notesStartSound: return ["sonido", "aviso", "grabando", "escuchando", "empezar", "notas"]
        case .notesStopKey: return ["atajo", "teclado", "tecla", "parar", "detener", "saltar", "notas"]
        case .notesOnline: return ["online", "nube", "internet", "servidor", "mejores", "notas", "reuniones",
                                   "llamadas", "resumen"]
        case .tellVoicesApart: return ["voces", "personas", "participantes", "quien hablo", "quien dijo",
                                       "reuniones", "llamadas"]
        case .rememberVoices: return ["recordar", "voces", "nombres", "personas", "olvidar", "reuniones",
                                      "llamadas"]
        case .knownWords: return ["palabras", "nombres", "ortografia", "vocabulario", "transcripcion",
                                  "reuniones", "llamadas", "dictado", "reemplazar"]
        case .ownClaudeKey: return ["clave", "claude", "anthropic", "api", "modelo", "notas", "tareas",
                                    "reuniones", "llamadas"]
        case .cleanup: return ["limpiar", "puntuacion", "muletillas", "ordenar"]
        case .pauseMusic: return ["musica", "pausa", "pausar", "hablar"]
        case .tapToLock: return ["tocar", "pulsar", "bloquear", "manos libres", "empezar", "parar", "dictado",
                                 "tecla"]
        case .pastDictations: return ["historial", "dictados", "anteriores", "borrar", "eliminar", "dictado"]
        case .sayPunctuation: return ["puntuacion", "coma", "punto", "nueva linea", "parrafo", "comandos",
                                      "dictado"]
        case .scratchThat: return ["borra eso", "deshacer", "borrar", "comandos", "dictado"]
        case .savedTexts: return ["textos guardados", "fragmentos", "sustitucion", "comandos", "dictado"]
        case .learnFromFixes: return ["aprender", "corregir", "correcciones", "recordar", "palabras", "dictado"]
        case .clipboardHistory: return ["portapapeles", "historial", "copiar", "pegar", "borrar"]
        case .neverRecorded: return ["contraseña", "ignorar", "privado", "omitir", "portapapeles"]
        case .clipboardShortcut: return ["atajo", "tecla", "portapapeles"]
        case .autoPaste: return ["pegar", "portapapeles", "automatico"]
        case .clipboardPause: return ["pausa", "pausar", "privacidad", "privado", "parar", "detener",
                                      "portapapeles", "historial", "reanudar"]
        case .forgetOldCopies: return ["olvidar", "borrar", "eliminar", "antiguas", "antiguos", "viejas", "dias",
                                       "borrado automatico", "autoborrado", "privacidad", "portapapeles"]
        case .agentConnections: return ["desconectar", "conectar", "desinstalar", "quitar", "claude", "codex",
                                        "agentes"]
        case .gateHotkey: return ["aprobar", "permitir", "atajo", "solicitud", "tecla", "responder"]
        case .promptSound: return ["sonido", "aviso", "notificacion", "solicitud"]
        case .usageWarning: return ["uso", "limite", "aviso", "semanal", "horas", "claude"]
        case .givingUp: return ["tiempo", "espera", "esperar", "devolver"]
        case .rules: return ["politica", "reglas", "permitir", "denegar", "bloquear"]
        case .permissionCalendar: return ["calendario", "permiso", "privacidad"]
        case .permissionMicrophone: return ["microfono", "permiso", "privacidad"]
        case .permissionInputMonitoring: return ["teclado", "teclas", "permiso", "privacidad", "entrada"]
        case .permissionAccessibility: return ["accesibilidad", "escribir", "permiso", "privacidad"]
        case .permissionScreenAudio: return ["grabacion de pantalla", "audio del sistema", "otra parte", "llamada",
                                             "captura", "grabar", "permiso", "privacidad"]
        case .permissionAutomation: return ["automatizacion", "permiso", "spotify", "musica"]
        case .plans: return ["plan", "planes", "plus", "pro", "gratis", "mejorar", "precio", "comprar",
                             "suscribirse", "suscripcion", "mensual", "anual", "cancelar", "reembolso",
                             "gestionar", "cuenta"]
        case .licenceKey: return ["licencia", "clave", "suscripcion", "compra", "comprar", "prueba", "cuenta"]
        case .checkPlan: return ["comprobar", "plan", "pagado", "actualizar", "suscripcion", "otro mac"]
        }
    }

    /// Whether the row exists in the Settings shown now. The call languages and
    /// the way to past calls only while call notes are on (`callNotesOn`), as
    /// on the Voice page. "Write notes online" only with call notes on and
    /// notes online shown (`notesOnlineOn`). "Only show the notch when
    /// something's happening" only where the notch stands in for a camera
    /// housing the screen doesn't have (`idleHideOn`), as on General.
    @MainActor
    func isAvailable(callNotesOn: Bool = SettingsAnchor.callNotesAreOn,
                     notesOnlineOn: Bool = SettingsAnchor.notesOnlineShown,
                     idleHideOn: Bool = SettingsAnchor.idleHideShown) -> Bool {
        switch self {
        // Only a build that could send one shows the switch.
        case .crashReports: return CrashReporter.bundleDSN != nil
        case .usageCounts: return UsageCounts.bundleEndpoint != nil
        case .callLanguages, .pastCalls, .tellVoicesApart, .rememberVoices, .ownClaudeKey: return callNotesOn
        case .notesOnline: return callNotesOn && notesOnlineOn
        case .hidesWhenIdle: return idleHideOn
        default: return true
        }
    }

    /// Read the way General reads it: the row is drawn only over a stand-in
    /// for the camera housing.
    @MainActor
    static var idleHideShown: Bool { NotchScreen.target?.standInCutout != nil }

    /// Read the way the call notes' model reads its switch.
    @MainActor
    static var callNotesAreOn: Bool { MeetingNotesModel.isOn }

    /// "Write notes online" is there only while notes online are switched on,
    /// and for a subscriber: nobody else's notes go online.
    @MainActor
    static var notesOnlineShown: Bool {
        CloudNotesService.shared.isOn && CloudNotesService.shared.plan().limits.writesNotesOnline
    }

    /// Matching settings for the search field, best first.
    @MainActor
    static func search(_ query: String, callNotesOn: Bool = callNotesAreOn,
                       notesOnlineOn: Bool = notesOnlineShown,
                       idleHideOn: Bool = idleHideShown) -> [SettingsAnchor] {
        allCases
            .filter {
                $0.isAvailable(callNotesOn: callNotesOn, notesOnlineOn: notesOnlineOn, idleHideOn: idleHideOn)
            }
            .compactMap { anchor -> (SettingsAnchor, Int)? in
                SettingsSearch.score(query: query, title: anchor.title,
                                     keywords: anchor.keywords + anchor.spanishKeywords,
                                     page: anchor.pane.title).map { (anchor, $0) }
            }
            // Stable among equals: the order above is page order.
            .enumerated()
            .sorted { $0.element.1 != $1.element.1 ? $0.element.1 > $1.element.1 : $0.offset < $1.offset }
            .map(\.element.0)
    }
}

extension View {
    /// Marks the row a link or a search result for `anchor` lands on: the page
    /// scrolls to it, and it lights up for a moment.
    func settingsAnchor(_ anchor: SettingsAnchor) -> some View {
        modifier(SettingsAnchorHighlight(anchor: anchor))
    }
}

private struct SettingsAnchorHighlight: ViewModifier {
    let anchor: SettingsAnchor
    /// Optional so a pane can be drawn on its own — the state gallery draws
    /// Settings pages without the settings window's model. In that window it
    /// is always there.
    @Environment(SettingsModel.self) private var model: SettingsModel?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .id(anchor)
            .background {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.accentColor.opacity(model?.highlighted == anchor ? 0.22 : 0))
                    .padding(-6)
                    .animation(Motion.swap.animation(reduceMotion: reduceMotion), value: model?.highlighted)
                    .allowsHitTesting(false)
            }
    }
}
