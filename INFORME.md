# INFORME.md — VRHands (iOS 27)

## Resumen
Se implementaron las **Fases 1 a 6** de la guía maestra en modo autónomo usando únicamente frameworks oficiales de Apple (sin dependencias de terceros), Swift 6 y SDK de iOS 27 en GitHub Actions (`runs-on: xcode-27`).

## Enlace al `.ipa` compilado
- **Repositorio**: https://github.com/apopingas/VRHands
- **Workflow en verde (final, Fases 1–6)**: https://github.com/apopingas/VRHands/actions/runs/51913104318
- **Artifact**: `VRHands` (contiene `VRHands.ipa` sin firmar, `249 299 bytes`, ID `17897854891`)
- **Descarga directa desde la pestaña Actions** del run `51913104318` (o con `gh run download 51913104318 -n VRHands -R apopingas/VRHands`).

## Qué funciona en compilación y pruebas automáticas
1. **Paquete Swift puro (`VRHandsCore`)** — `swift test` ejecutado y en verde **antes** de cada compilación de Xcode:
   - `HandTypes`: 21 articulaciones, 20 segmentos óseos, conversión de coordenadas de Vision (origen abajo-izquierda), filtro de confianza ≥ 0,4, aceleración total en g.
   - `OneEuroFilter`: escalar, 2D, 3D y por articulación para reducir temblor con bajo retraso.
   - `HandDepthEstimator`: `Z = fx * longitud_real / longitud_px` usando muñeca→middleMCP (9 cm) e indexMCP→littleMCP (7 cm), tomando la estimación menor; calibración a 40 cm y reproyección a coordenadas mundo.
   - `GestureRecognizer`: pellizco normalizado por tamaño de palma con histéresis (0,25 / 0,35) y debounce (3 lecturas), clic corto, arrastre, redimensionamiento con dos manos y menú de palma (1 s).
   - `StereoMath`: matrices de vista por ojo (±IPD/2), proyección desde `camera.intrinsics` adaptada al recorte, distorsión de barril `k1`/`k2`/centro/escala.
   - `RaycastMath`: rayo desde la cabeza pasando por el punto de pellizco e intersección rayo-plano con UV local.
   - `BodyMotionDetector`: calibración de pie (3 s), recalibración sentado, agachado (> 30 cm / 0,2 s), levantado (< 10 cm) y salto (impulso > 1,35 g + caída libre < 0,35 g durante > 0,15 s + subida en ARKit).
   - `ThermalPolicy`: ajuste automático para `nominal`, `fair`, `serious` (manos 15 Hz, navegador 5 fps, resolución ≤ 75 %) y `critical`.
2. **App iOS (`VRHands`, XcodeGen + `xcodebuild Release -sdk iphoneos`)**:
   - `ARKit` (`ARWorldTrackingConfiguration`, planos H/V, gravedad, formato 60 fps moderado, avisos de tracking limitado e interrupciones, sin retener `ARFrame`).
   - `CoreMotion` (100 Hz `deviceMotion` + `CMAltimeter` para altitud relativa + rotación de respaldo si ARKit pierde tracking).
   - `Vision` (`DetectHumanHandPoseRequest`, `maximumHandCount = 2`, en tarea asíncrona con descarte de fotogramas si hay una petición en curso).
   - `Metal` + `CVMetalTextureCache`: passthrough YCbCr→RGB en GPU sin copias por CPU, render estéreo triple búfer a atlas offscreen con profundidad, distorsión de barril y overlay de manos encima de ventanas.
   - `World`: `Window3D`, `WindowManager` (máx. 3 ventanas, barra de arrastre, cierre, cursor 3D, menú de palma).
   - `Apps`: `BrowserApp` (`WKWebView` oculto con `takeSnapshot` sin solapar + JS click/scroll/input), `VirtualKeyboard` 3D, `ClockApp` y `SettingsApp` (persistencia en `UserDefaults`).
   - `InputProvider`: protocolo desacoplado de ARKit/Vision listo para futuro driver de SteamVR.

## Qué falta probar (requiere iPhone 12 mini físico)
- Todos los puntos de verificación en dispositivo real están listados en [`PRUEBAS.md`](PRUEBAS.md) (cámara, manos, calibración 40 cm, visor estéreo, distorsión confortable, ventanas 3D con manos, navegador + teclado, detección de agachado/salto y sesión térmica de 20 minutos).

## Errores pendientes y avisos conocidos
- **Errores de compilación o test**: **0** (workflow final en verde).
- **Avisos menores de SDK iOS 27 (no bloqueantes)**:
  - `projectionMatrix(for:viewportSize:zNear:zFar:)` está marcado como obsoleto en iOS 27.0 en favor de `projectionMatrixForViewRotationAngle:viewportSize:zNear:zFar:`. No se sustituyó sin verificar su firma exacta en el SDK.
- **Limitaciones de plataforma documentadas**:
  - Passthrough monocular (una sola cámara), campo de visión limitado y profundidad de mano estimada sin LiDAR.
  - En `BrowserApp`, los vídeos con DRM pueden verse en negro y los `<iframe>` de otro origen no responden a `elementFromPoint`/JS.

## Historial de compilaciones en GitHub Actions (8 / 30 máximo)
| # | Run ID | Resultado | Descripción |
|---|--------|-----------|-------------|
| 1 | `51908695640` | ❌ failure | Fase 1: error `NSLock.lock()` dentro de `Task.detached` (corregido con helpers síncronos) |
| 2 | `51909509772` | ✅ success | Fase 1 en verde (1m53s) |
| 3 | `51909811111` | ✅ success | Fase 2 en verde (1m30s) |
| 4 | `51910091966` | ✅ success | Fase 3 en verde (1m46s) |
| 5 | `51910926139` | ❌ failure | Fase 4: `testJumpDetectionRequiresImpulseFreeFallAndRise` detectó sobrescritura de `preJumpHeight` |
| 6 | `51911636543` | ❌ failure | Fase 4: signo de aceleración de despegue en CoreMotion |
| 7 | `51911758191` | ✅ success | Fase 4 en verde (2m2s) |
| 8 | `51913104318` | ✅ success | Fases 5 y 6 en verde (2m7s) — `.ipa` final |
