# DECISIONES.md

Registro de decisiones técnicas tomadas durante la implementación autónoma de VRHands (iOS 27, Swift 6, solo frameworks oficiales de Apple).

1. **Runner de GitHub Actions (`xcode-27`)**:
   - La guía menciona `runs-on: macos-26` con nota de verificar qué imagen incluye Xcode 27.
   - Según `actions/runner-images` (diciembre 2026), Xcode 27 se distribuye en la imagen `xcode-27` (macOS 27), no en `macos-26`. El workflow usa `runs-on: xcode-27` y selecciona `/Applications/Xcode_27.app` (con fallback a `/Applications/Xcode.app`).

2. **Paquete Swift separado (`VRHandsCore`)**:
   - Contiene la lógica pura y comprobable sin cámara ni dispositivo: tipos de mano (21 articulaciones y huesos), filtro One Euro, estimación de profundidad y unprojection, gestos de pellizco/palma/redimensionamiento, movimiento corporal (calibración, agachado, levantado, salto), matemáticas estéreo y distorsión de barril, raycast rayo-plano y política térmica.
   - Usa `XCTest` en `VRHandsCoreTests` para compatibilidad estándar con `swift test` en el runner macOS.
   - En `project.yml`, se enlaza como paquete local para que la app iOS comparta exactamente el mismo código probado.

3. **Concurrencia estricta en Swift 6**:
   - `SWIFT_VERSION: "6.0"` con `SWIFT_STRICT_CONCURRENCY: targeted` para mantener seguridad en límites de concurrencia sin bloquear innecesariamente interoperabilidad con APIs Objective-C de ARKit/Metal/CoreMotion/WKWebView.

4. **Protocolo `InputProvider` (preparación futura para SteamVR)**:
   - Se define `InputProvider` desacoplado de ARKit/Vision para cabeza (pose 6DoF + estado tracking), manos (esqueletos 3D y gestos) y eventos corporales (`standing`, `crouching`, `jumping`, `headMoved`). El renderer consume este estado sin acoplarse a la fuente de vídeo/entrada.

5. **Orientación y coordenadas**:
   - `UIInterfaceOrientationLandscapeRight` fija, `UISupportedInterfaceOrientations` restringido.
   - La cámara de ARKit en `landscapeRight` entrega `CVPixelBuffer` nativo alineado; las coordenadas normalizadas de Vision tienen origen abajo-izquierda, por lo que se convierten explícitamente (`y_img = 1 - y_vision`) al proyectar o calcular píxeles.

6. **Política de dependencias**:
   - Cero dependencias de terceros. Solo SwiftUI, ARKit, CoreMotion, Vision, Metal, MetalKit, simd, CoreVideo, WebKit, CoreGraphics, CoreText, AVFAudio, os y Foundation.

7. **Texturas de mini apps y teclado 3D**:
   - ClockApp, SettingsApp y Keyboard dibujan su interfaz a `MTLTexture` usando `CoreGraphics` + `CoreText` (sin asignaciones innecesarias por fotograma; solo se redibuja cuando cambia el estado o el segundo).
   - BrowserApp usa un `WKWebView` oculto detrás de la vista Metal, captura con `takeSnapshot` a 10–15 fps (5 fps en estado térmico `serious`) sin solapar capturas y envía clics/scroll/texto mediante JavaScript (`elementFromPoint`, `scrollBy`, `value` + evento `input`).
