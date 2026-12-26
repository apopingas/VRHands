# PRUEBAS.md — Lista de verificación en iPhone 12 mini (iOS 27)

> Ninguno de los criterios que requieren cámara, ARKit, CoreMotion, visor o uso real en el teléfono se da por cumplido automáticamente. Marca cada casilla al probar el `.ipa` en tu iPhone 12 mini (firmado con AltStore o Sideloadly).

## Fase 1. Cámara y manos (pantalla normal)
- [ ] El `.ipa` se firma e instala correctamente con AltStore / Sideloadly.
- [ ] Al abrir la app, solicita permiso de cámara (`NSCameraUsageDescription`) y movimiento (`NSMotionUsageDescription`).
- [ ] En **Modo Mono**, se ve la imagen de la cámara trasera (1x) fluida en orientación horizontal derecha (`LandscapeRight`).
- [ ] Los 21 puntos y 20 segmentos por mano siguen ambas manos en tiempo real sin desfase molesto.
- [ ] El panel de depuración muestra: FPS, latencia de Vision (ms), número de manos, confianza, estado térmico, estado de tracking y lectura de **CoreMotion** (`|a|` en g, giroscopio rad/s, altitud relativa del barómetro).
- [ ] La pantalla no se apaga durante la sesión (`isIdleTimerDisabled = true`).

## Fase 2. Pellizco y profundidad
- [ ] Al pulsar **Calibrar 40 cm** con la mano abierta a ~40 cm, la profundidad estimada (`Prof. mano`) se acerca a 40 cm.
- [ ] Al acercar y alejar la mano, la distancia en cm cambia de forma coherente y estable.
- [ ] El filtro One Euro suaviza el temblor de los puntos sin introducir retraso molesto al mover rápido la mano.
- [ ] El pellizco (pulgar + índice) casi no genera falsos positivos y cambia de color (naranja/magenta) al activarse.
- [ ] Un pellizco corto dispara el sonido de clic.

## Fase 3. Estéreo y passthrough
- [ ] En **Modo VR**, ambos ojos muestran el passthrough y la distorsión de barril se ve cómoda a través de las lentes del visor.
- [ ] El cubo 3D de prueba se queda fijo en la habitación al girar y trasladar la cabeza (6DoF).
- [ ] Si ARKit pierde tracking (tapa la cámara o muévela muy rápido), aparece el aviso en el HUD, se congela la posición y la rotación continúa con CoreMotion.

## Fase 4. Ventanas 3D, menú de palma y movimiento del cuerpo
- [ ] Mostrar la palma abierta hacia la cara durante ~1 segundo abre el **Menú de Apps** (o usar el botón **Menú** del HUD).
- [ ] Se pueden abrir hasta 3 ventanas simultáneas (Navegador, Reloj, Ajustes); abrir una cuarta reemplaza la más antigua.
- [ ] El cursor 3D amarillo aparece sobre la ventana apuntada por el rayo cabeza→pellizco.
- [ ] Pellizco y mover en la barra superior arrastra la ventana en el espacio.
- [ ] Dos pellizcos simultáneos redimensionan la ventana con foco.
- [ ] Pellizco corto en el botón **✕** (esquina superior derecha) cierra la ventana.
- [ ] El esqueleto de las manos se dibuja **por encima** de las ventanas.
- [ ] **Calibración de cuerpo**: de pie y quieto 3 s fija la altura de referencia; **Altura sentado** recalibra al instante.
- [ ] Agacharse > 30 cm durante > 0,2 s cambia `Cuerpo:` a `crouching`; volver a < 10 cm vuelve a `standing`.
- [ ] Saltar (con visor bien sujeto y espacio despejado) cambia `Cuerpo:` a `jumping`.

## Fase 5. Apps
- [ ] **Navegador 3D**: carga DuckDuckGo, permite hacer clic con pellizco y scroll con pellizco+arrastre.
- [ ] Al enfocar un campo de texto en la web, se abre el **Teclado 3D** y las teclas escriben, borran (`⌫`) y envían (`⏎`).
- [ ] Nota esperada: los vídeos con DRM pueden verse en negro y los `<iframe>` de otro origen no responden a `elementFromPoint`/JS.
- [ ] **Reloj**: muestra hora HH:MM:SS, fecha, estado corporal y estado térmico.
- [ ] **Ajustes**: permite variar IPD, `k1`, `k2`, escala de lente, centro X y resolución interna; los cambios se mantienen tras cerrar y reabrir la app (`UserDefaults`).

## Fase 6. Pulido y control térmico
- [ ] 20 minutos continuos de uso en iPhone 12 mini sin cierres ni caídas de memoria.
- [ ] Si el dispositivo entra en estado térmico `serious`, las manos bajan a 15 Hz, el navegador a 5 fps y la resolución interna se limita a 75 %.
- [ ] El rendimiento se mantiene utilizable durante la sesión completa.
