# EcoSync

Prueba de conectividad SmartDeviceLink (SDL) para un **Ford EcoSport Impulse 2018**, unidad original **SYNC 3 2.3.18095** con pantalla sin funciones táctiles y controles físicos. EcoSync muestra la etapa de conexión, el resultado de `RegisterAppInterface`, las capacidades anunciadas por el sistema y los últimos 100 eventos con fecha y hora. La sección **Accesorios detectados** permite inspeccionar los dispositivos que iOS expone antes de iniciar SDL.

EcoSync es una aplicación privada de uso personal. Se instala directamente mediante firma de desarrollo en el **iPhone 18 Pro**. No se planean publicaciones en App Store, TestFlight, distribución comercial ni monetización.

El propietario confirmó el registro con el **iPhone 18 Pro**, SDL **7.6.1** y el ID de desarrollo `1234` en la unidad original. EcoSync apareció en **Aplicaciones móviles** y SYNC mostró **EcoSync — Conectado**. La pantalla de conducción de ECO-004 todavía requiere validación en ese vehículo.

## Requisitos y dependencia

- macOS con **Xcode 16 o posterior** para abrir el proyecto. Se usó **Xcode 27.0 (27A266a)** con el SDK de iOS 27.0, compilador Apple Swift 6.4 en modo Swift 5 y el runtime de Simulator iOS 26.4.
- El proyecto declara **iOS 17.0** como mínimo. La instalación en un iPhone requiere un Xcode compatible con la versión de iOS instalada, un equipo de desarrollo y un perfil de firma.
- **SmartDeviceLink iOS 7.6.1**, última versión estable publicada al implementar el PoC. Se vincula y se integra el XCFramework oficial con slices iOS arm64 y Simulator arm64/x86_64. El docset adjunto sirve como referencia local. [Versión oficial 7.6.1 y archivos](https://github.com/smartdevicelink/sdl_ios/releases/tag/7.6.1)

Desde la raíz del repositorio:

```sh
./Scripts/prepare-sdl.sh
open EcoSync.xcodeproj
```

El script usa `~/Downloads/SmartDeviceLink-7.6.1.xcframework.zip` cuando está disponible. Si falta, descarga el archivo oficial. También acepta una ruta al ZIP como primer argumento. Verifica SHA-256 antes de extraerlo en `Vendor/`. El XCFramework y los artefactos de Xcode se mantienen fuera del repositorio.

## Estructura

| Ruta | Contenido |
| --- | --- |
| `EcoSync.xcodeproj/` | Proyecto y esquema compartido EcoSync |
| `EcoSync/EcoSyncApp.swift`, `EcoSync/DiagnosticsView.swift` | Aplicación y pantalla de diagnóstico SwiftUI |
| `EcoSync/ConnectionService.swift` | Estados, temporizador por etapa y bitácora compartida |
| `EcoSync/AccessoryDiscoveryService.swift` | Lectura de ExternalAccessory, observación de cambios y coincidencia con las declaraciones de la app |
| `EcoSync/SmartDeviceLinkSession.swift` | Adaptador de SDLManager, capacidades, menú, estados y envío de texto con `Show` |
| `EcoSync/DrivingData.swift`, `EcoSync/DrivingScreenPresenter.swift` | Proveedores inyectables, simulaciones, composición y ritmo de envío |
| `EcoSync/DrivingPreview.swift` | Vista previa y controles de simulación en el iPhone |
| `EcoSync/Info.plist` | Protocolos iAP publicados por SDL, modo de accesorio externo y descripción de acceso a red local |
| `EcoSyncTests/` | Pruebas unitarias con un transporte controlado |
| `Scripts/prepare-sdl.sh` | Instalación reproducible del SDK fijado |

El modo TCP usa la configuración de depuración del SDK y el ID de prueba `1234`. El modo físico usa la configuración iAP y muestra `1234` como **identificador de desarrollo no oficial**. El campo es editable y admite un ID autorizado para el ensayo. El uso personal y el valor `1234` no conceden autorización de Ford ni acceso de iOS al accesorio. El PoC desactiva el transporte secundario TCP de SDL, así que el modo físico permanece en iAP. No usa CoreBluetooth, Bonjour ni permisos de micrófono o ubicación. [Configuración iOS de SDL](https://smartdevicelink.com/en/guides/iOS/getting-started/sdk-configuration/), [privacidad de red local de Apple](https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy)

Cuando SDL confirma el registro, el adaptador lee versión RPC, datos de pantalla, plantillas, botones y diseños de menú cuando el sistema los anuncia. Espera a que el SDK esté listo y EcoSync tenga nivel HMI `FULL` antes de intentar `AddCommand`. Si la unidad anuncia diseños de menú o capacidades de pantalla y entrada compatibles con el menú de texto de SDL clásico, solicita **EcoSync — Conectado** como comando de texto y registra la respuesta. La selección genera un evento independiente. Versiones anteriores de SDL admiten comandos de menú de texto sin anunciar los diseños modernos. [Documentación oficial de SDL para iOS](https://smartdevicelink.com/en/guides/iOS/)

## Pantalla de conducción simulada (ECO-004)

La vista **Conducción simulada** del iPhone permite iniciar, pausar y reiniciar una ruta determinista con giros a derecha e izquierda, un tramo recto y llegada. La distancia cambia cada dos segundos mientras corre la prueba. La pista, el artista y el estado de reproducción pertenecen a otra simulación. **Anterior**, **Siguiente** y **Reproducir/Pausar** solo actúan sobre esos datos de prueba.

En SYNC se usa la plantilla predeterminada de EcoSync. Se envía un `Show` con campos `mainField1...4` anunciados y en el orden disponible. Con cuatro campos se separan maniobra, calle e instrucción, pista y artista/estado. Con dos o tres campos se compactan ambas secciones. Con un solo campo se reserva espacio para las dos secciones si caben. Cuando falta espacio, la distancia y el título tienen prioridad sobre los detalles. Si el espacio es insuficiente para mostrar ambas secciones, el iPhone lo indica y se omite el envío. Las señales de dirección son glifos de texto reservados para campos UTF-8 anunciados. Su apariencia en el Ford sigue pendiente. [Capacidades de pantalla SDL](https://smartdevicelink.com/en/guides/core/integrating-your-hmi/developing-the-hmi-ui/)

La bitácora registra la versión RPC, los campos, sus dimensiones, los límites usados, las plantillas, las capacidades gráficas, los botones y los RPC de navegación permitidos por la política actual. ECO-004 usa datos de pantalla de `RegisterAppInterface` en unidades antiguas y el reporte `DISPLAYS` de SDL cuando está disponible. El presentador solo envía texto con HMI `FULL`, contexto `MAIN` y permiso para `Show`. Envía como máximo una solicitud cada dos segundos, descarta duplicados y conserva el estado más reciente al reconectar. La primera aceptación y los rechazos quedan en la bitácora. Un rechazo pausa los envíos hasta que cambie el contexto, el permiso o la sesión.

### Audio y controles

- **Simulación de ECO-004.** Los proveedores no reproducen sonido. EcoSync no activa una sesión de audio, solicita una fuente ni se anuncia como app SDL de medios. Registra las transiciones de HMI y audio que entrega el SDK.
- **Reproducción propia.** Una futura función con audio de EcoSync podría publicar sus metadatos mediante `MPNowPlayingInfoCenter` y manejar comandos propios con `MPRemoteCommandCenter`. [Apple Media Player](https://developer.apple.com/documentation/mediaplayer/mpnowplayinginfocenter)
- **Apple Music.** MusicKit ofrece `ApplicationMusicPlayer` para reproducción de la app y `SystemMusicPlayer` para interactuar con Música. Su uso requiere revisar la autorización de MusicKit y los requisitos de biblioteca o catálogo. Esta versión no solicita acceso a Música. [Apple MusicKit](https://developer.apple.com/documentation/musickit/systemmusicplayer), [autorización de Música](https://developer.apple.com/documentation/musickit/musicauthorization)
- **Otras aplicaciones.** ECO-004 no tiene acceso a metadatos globales o controles privados de Spotify, YouTube Music u otras apps. La coexistencia con su audio por USB o Bluetooth queda pendiente de prueba física.
- **Controles Ford.** SDL reserva Play/Pause y Seek a apps de medios. OK puede estar disponible para otros tipos de app. El enum público de botones SDL 7.6.1 no publica un botón Back genérico. EcoSync no se suscribe a los botones del Ford. Registra `OnButtonPress` y `OnButtonEvent` si el SDK los entrega, además de la selección del menú SDL existente. [Botones SDL y requisitos](https://2406.smartdevicelink.com/en/guides/iOS/displaying-a-user-interface/template-subscription-buttons/)

### GPS real

Integrar un proveedor de CoreLocation y uno de rutas MapKit requiere autorización de ubicación, definición del destino y la ruta, estimación del progreso y los desvíos, y umbrales de frescura ante pérdida de señal. Esas funciones requerirán validación independiente antes de sustituir los datos simulados.

## Compilar y probar

```sh
xcodebuild -project EcoSync.xcodeproj -scheme EcoSync \
  -destination 'platform=iOS Simulator,name=iPhone 17' \
  -parallel-testing-enabled NO test

xcodebuild -project EcoSync.xcodeproj -scheme EcoSync \
  -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
```

### Emulador TCP

1. Inicia una instancia de [Manticore](https://smartdevicelink.com/resources/manticore/) con su HMI en el navegador. Copia el **host y puerto TCP móvil**, que son distintos de la URL de la HMI. También puedes usar [SDL Core y la Generic HMI](https://github.com/smartdevicelink/sdl_core) en una máquina local, normalmente en el puerto **12345**. [Guía oficial de conexión SDL para iOS](https://smartdevicelink.com/en/guides/iOS/getting-started/connecting-to-an-infotainment-system/)
2. Ejecuta EcoSync en el iPhone 17 Simulator desde Xcode. Selecciona **Emulador TCP**. Si SDL Core corre en la misma Mac y publica su puerto móvil en loopback, usa `127.0.0.1:12345`. Si corre en otra máquina o VM, ingresa su dirección alcanzable. En un iPhone físico conectado a un emulador en la red local, acepta el permiso de red local si iOS lo solicita y mantén EcoSync en primer plano.
3. Pulsa **Conectar**. Verifica **Transporte conectado**, **Registrando** y **Registrado** en la bitácora. Abre **EcoSync** desde la HMI del emulador para llegar a `FULL`. Si el sistema acepta la solicitud de menú, selecciona **EcoSync — Conectado** y comprueba el evento de selección.
4. Pulsa **Desconectar**, espera a que vuelva **Conectar** y repite. Para probar pérdida de transporte, también puedes detener la instancia con la sesión activa. EcoSync registra la desconexión y espera al intento de reconexión del SDK. El PoC tiene un plazo de 45 segundos para cada etapa de conexión, incluido el nuevo intento tras la desconexión.

### Instalar en iPhone 18 Pro

1. Conecta el iPhone desbloqueado a la Mac mediante un cable de datos y confirma la confianza si se solicita. En Xcode agrega tu Apple Account y elige tu **Team** en **Signing & Capabilities** del target EcoSync, con firma automática. El identificador de ejemplo es `com.zurielbf.ecosync`. Usa un identificador disponible para tu equipo si Xcode reporta un conflicto y confirma con Ford cuál debe usarse para un ensayo autorizado.
2. Selecciona el iPhone 18 Pro físico como destino y pulsa **Run**. Activa **Modo de desarrollador** en **Configuración → Privacidad y seguridad** si iOS lo solicita y sigue el reinicio y la confirmación de iOS. Si iOS solicita confiar en el desarrollador, usa **Configuración → General → VPN y administración de dispositivos**. [Modo de desarrollador de Apple](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device)
3. Confirma que EcoSync abre. La firma de desarrollo permite instalar la app en el teléfono. La autorización de AppLink corresponde al acceso al vehículo.

## Descubrimiento de accesorios (ECO-002)

Al abrir EcoSync o volver a la app activa, **Accesorios detectados** consulta `EAAccessoryManager.shared().connectedAccessories`. También se actualiza con las notificaciones de conexión o desconexión de iOS y al pulsar **Actualizar accesorios**. Puedes usarlo con cualquier modo seleccionado y sin ingresar un ID de SDL. Cada fila muestra los datos que iOS entrega. Los campos vacíos se muestran como **No disponible**. La bitácora registra el motivo de cada búsqueda, los cambios de conexión y los conteos, sin registrar nombres, números de serie, identificadores de accesorios ni protocolos anunciados por dispositivos individuales. [Apple EAAccessoryManager](https://developer.apple.com/documentation/externalaccessory/eaaccessorymanager)

ExternalAccessory solo muestra los accesorios que iOS hace visibles a EcoSync por esta API. Otros dispositivos USB o Bluetooth y sus funciones de audio pueden seguir disponibles por otras vías. iOS puede avisar de una conexión antes de terminar la autenticación y, en ese caso, entregar una lista vacía de protocolos temporalmente. Usa **Actualizar accesorios** después de que la conexión se estabilice. [Apple EAAccessoryDidConnect](https://developer.apple.com/documentation/foundation/nsnotification/name-swift.struct/eaaccessorydidconnect)

| Resultado | Evidencia |
| --- | --- |
| **Protocolo declarado compatible encontrado** | Un protocolo anunciado coincide exactamente con una entrada de `UISupportedExternalAccessoryProtocols` del paquete de EcoSync. La unidad está visible en esta prueba. La coincidencia por sí sola no confirma una sesión iAP ni autorización de AppLink. |
| **Accesorio visible sin protocolos coincidentes** | iOS expuso el accesorio. Su lista actual está vacía o sus protocolos difieren de los declarados por EcoSync. Revisa la lista y repite la búsqueda cuando la conexión se estabilice. |
| **No se detectaron accesorios mediante ExternalAccessory** | iOS no expuso ningún accesorio en esa búsqueda. El resultado por sí solo no descarta AppLink en la unidad. |

El descubrimiento solo hace lecturas. **Transporte conectado** se muestra si el SDK SDL logra abrir iAP al iniciar el modo físico. **Registrado** se muestra cuando la unidad acepta `RegisterAppInterface`. Una prueba completa documenta las tres etapas por separado. [Apple External Accessory](https://developer.apple.com/documentation/externalaccessory), [transportes SDL](https://smartdevicelink.com/en/guides/sdl-overview-guides/getting-started/establishing-a-transport/)

## Siguiente prueba con el Ford

### Pantalla ECO-004 y coexistencia de audio

1. Estaciona el EcoSport, aplica el freno de estacionamiento y verifica SYNC **2.3.18095**. Inicia música real en el iPhone 18 Pro por USB antes de abrir EcoSync y anota la fuente y la pista iniciales.
2. Con EcoSync en primer plano, conecta con **Ford SYNC físico** y el ID permitido para el ensayo. Abre EcoSync desde **Aplicaciones móviles**. Revisa si la música real continúa, si cambia la fuente, qué HMI y estado de audio aparecen, y si la bitácora registra aceptación de `Show` o un código de rechazo.
3. Pulsa **Iniciar ruta** en el iPhone mientras el vehículo sigue estacionado. Comprueba que SYNC muestra la navegación y la pista simuladas juntas. Observa al menos un cambio de maniobra y usa **Siguiente** y **Anterior** en el iPhone. Comprueba que cada cambio conserva la otra sección. Revisa distancia, legibilidad, truncamiento y glifos de dirección.
4. Prueba Play/Pause, pista siguiente/anterior, OK giratorio y Atrás del Ford. Registra qué hace cada control, si se modifica la música real y qué eventos SDL aparecen. Repite la prueba de coexistencia con música por Bluetooth si la configuración del Ford admite esa combinación. Anota por separado medio de conexión SDL y fuente de audio.
5. Sal de EcoSync en SYNC y vuelve. Después desconecta y reconecta el cable. Comprueba que, tras un nuevo registro y al volver a la pantalla principal de EcoSync, aparece el estado más reciente. Para compartir el resultado basta una captura del texto y los eventos relevantes sin datos personales.


### Descubrimiento por USB y Bluetooth

1. Estaciona el EcoSport, activa el freno de estacionamiento y enciende SYNC 3 en modo accesorio. Verifica la versión **2.3.18095**. En el iPhone 18 Pro desbloqueado, abre EcoSync y pulsa **Actualizar accesorios** con el USB desconectado para obtener una lectura de referencia.
2. Empareja y conecta el iPhone a SYNC por Bluetooth, con el USB todavía desconectado. Mantén EcoSync abierto. Registra el conteo, cualquier cambio automático y los protocolos visibles de SYNC, si aparece. Si el resultado no cambia, pulsa **Actualizar accesorios** y revisa la hora de la lectura. Esta etapa observa visibilidad con Bluetooth y el cable desconectado.
3. Mantén el emparejamiento Bluetooth y conecta un cable de datos al puerto multimedia USB del Ford, como indica el manual para AppLink con iPhone. Observa si se actualizan automáticamente el conteo y la hora. Pulsa **Actualizar accesorios** y expande la fila del accesorio si aparece para revisar sus datos, protocolos anunciados y coincidencias.
4. Desconecta el cable USB y observa si se registra la desconexión o si el accesorio sigue visible con Bluetooth activo. Repite la conexión USB una vez. Guarda las observaciones de ambas condiciones, incluso si la lista queda vacía, con la hora y la coincidencia obtenida. Omite nombres personalizados u otros datos personales al compartir capturas. [Manual Ford EcoSport 2018, SYNC 3 y AppLink](https://www.fordservicecontent.com/Ford_Content/Catalog/owner_information/2018-Ford-EcoSport-Owners-Manual-version-1_om_EN_US.pdf#page=377)

### Sesión SDL autorizada

1. Estaciona el EcoSport, acciona el freno de estacionamiento y enciende SYNC en modo accesorio. Verifica que siga en la versión **2.3.18095**. Empareja el iPhone con SYNC por Bluetooth y habilita **Aplicaciones móviles** si SYNC muestra ese ajuste. Si CarPlay se abre y oculta AppLink, cierra CarPlay para esta prueba.
2. Con el iPhone desbloqueado, conecta un cable USB de datos al puerto multimedia del Ford. Abre EcoSync, selecciona **Ford SYNC físico**, revisa el ID SDL y pulsa **Conectar**. EcoSync propone `1234` como ID de desarrollo no oficial. Úsalo cuando la política del equipo permita pruebas de desarrollo. Si Ford exige un ID autorizado o habilitar una política de prueba para esta unidad, cumple ese requisito antes del ensayo. Si SYNC devuelve un rechazo de registro, EcoSync muestra el código SDL recibido. [Manual Ford EcoSport 2018, SYNC 3 y AppLink](https://www.fordservicecontent.com/Ford_Content/Catalog/owner_information/2018-Ford-EcoSport-Owners-Manual-version-1_om_EN_US.pdf#page=377), [configuración de IDs SDL](https://smartdevicelink.com/en/guides/iOS/getting-started/sdk-configuration/)
3. En SYNC, entra con los botones físicos a **Aplicaciones móviles** y ejecuta la búsqueda si está disponible. Mantén EcoSync abierto y registra la última etapa de la bitácora dentro de los 45 segundos de cada etapa. Para confirmar el caso de una conexión tardía, repite con la búsqueda ya abierta y reconecta el cable.
4. Si aparece **Registrado**, abre **EcoSync** en SYNC. Si el menú aparece, selecciona **EcoSync — Conectado** y verifica los eventos de aceptación y selección en el iPhone. Desconecta el USB y registra la pérdida de la sesión. Reconecta el cable y documenta si se acepta un nuevo registro.
5. Prueba Bluetooth sin cable como un ensayo aparte únicamente si Ford confirma que la variante de SYNC ofrece AppLink/iAP inalámbrico para iPhone. El manual del EcoSport indica USB para iPhone. Registra por separado el medio físico usado. ExternalAccessory y este SDK no exponen al PoC una identificación fiable de USB frente a Bluetooth en la sesión.

### Cómo interpretar un bloqueo

| Resultado en EcoSync | Qué falta confirmar |
| --- | --- |
| **Esperando accesorio** hasta vencer el plazo | iOS debe exponer un protocolo compatible y el SDK debe abrir iAP. Revisa cable, puerto, AppLink y las condiciones de compatibilidad o autorización del fabricante. En **Accesorios detectados** puedes verificar de forma independiente qué expone iOS, incluso antes de pulsar **Conectar**. |
| **Transporte conectado**, sin servicio RPC | Hubo conexión de transporte. La negociación del servicio SDL sigue pendiente o falló. Guarda el código de error y confirma la compatibilidad del software de la unidad. |
| Respuesta de rechazo de `RegisterAppInterface` | El registro fue rechazado. Guarda el código SDL y consulta con Ford la política de AppLink, el ID y la elegibilidad de la unidad y del mercado. |
| Registro aceptado, menú ausente o rechazado | La conectividad SDL quedó demostrada. La disponibilidad del menú depende del nivel HMI, las capacidades y la política de RPC del sistema. |

Apple delega al fabricante del accesorio MFi la autorización de aplicaciones de terceros. Declarar protocolos en `Info.plist` permite que iOS los considere para la app. Ford debe confirmar si esta versión y variante regional de SYNC permite registrar EcoSync, y los requisitos aplicables de AppLink, ID SDL, política y aprobación. El mensaje previo de SYNC «no se encontraron aplicaciones adicionales» no identifica por sí solo la etapa fallida. [Apple External Accessory](https://developer.apple.com/documentation/externalaccessory), [transportes SDL](https://smartdevicelink.com/en/guides/sdl-overview-guides/getting-started/establishing-a-transport/), [Ford y SDL](https://smartdevicelink.com/members/ford/)

## Lista de validación

### Simulator y emulador

- [x] ECO-004: compilación y 32 pruebas en iPhone 17 Simulator con iOS 26.4.
- [x] Alcance de uso personal: compilación y 23 pruebas en iPhone 17 Simulator con iOS 26.4, incluidas las regresiones de descubrimiento y el rechazo del ID de desarrollo simulado.
- [x] Con el SDK real y un servidor local temporal de prueba del protocolo SDL se verificaron dos registros TCP, capacidades de prueba, aceptación y selección del menú, desconexión y nuevo registro. También se comprobó el manejo de un puerto TCP cerrado.
- [ ] Registro aceptado por SDL Core por TCP y capacidades anunciadas. Manticore solicitó inicio de sesión y la descarga de las imágenes oficiales para ejecutar Core localmente no terminó durante la validación.
- [ ] App visible en la HMI del emulador, menú aceptado y selección recibida.

### iPhone y vehículo

- [x] ECO-004: compilación firmada, instalación, apertura y 31 pruebas en el iPhone 18 Pro con iOS 27.2.1.
- [x] Alcance de uso personal: compilación firmada, instalación local y apertura de EcoSync en el iPhone 18 Pro con iOS 27.2.1. Pasaron las 22 pruebas aplicables, incluida una consulta real a ExternalAccessory.
- [x] ECO-002 (histórico): compilación firmada y 21 pruebas en el iPhone 17 con iOS 27.2.1.
- [ ] Visibilidad y protocolos de la unidad original observados en **Accesorios detectados** con Bluetooth y USB.
- [ ] Transporte iAP abierto con la unidad original.
- [x] Registro con la unidad original y menú **EcoSync — Conectado**, confirmados por el propietario antes de ECO-004.
- [ ] ECO-004: pantalla simultánea y cambios de datos visibles en la unidad original.
- [ ] ECO-004: coexistencia del audio real, botones del Ford y restauración de la pantalla en el vehículo.
- [ ] Capacidades anunciadas capturadas, menú seleccionado si se admite, desconexión y nuevo registro comprobados.

La bitácora se mantiene en memoria durante la ejecución. Para un ensayo físico, guarda capturas de la etapa alcanzada, el código SDL y las capacidades anunciadas. La sesión SDL inicial fue confirmada por el propietario. La pantalla de conducción y la coexistencia de audio en el Ford siguen pendientes.
