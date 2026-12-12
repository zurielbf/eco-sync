# EcoSync

Prueba de conectividad SmartDeviceLink (SDL) para un **Ford EcoSport Impulse 2018**, unidad original **SYNC 3 2.3.18095** con pantalla sin funciones táctiles y controles físicos. EcoSync muestra la etapa de conexión, el resultado de `RegisterAppInterface`, las capacidades anunciadas por el sistema y los últimos 100 eventos con fecha y hora. La sección **Accesorios detectados** permite inspeccionar los dispositivos que iOS expone antes de iniciar SDL.

EcoSync es una aplicación privada de uso personal. Se instala directamente mediante firma de desarrollo en el **iPhone 18 Pro**. No se planean publicaciones en App Store, TestFlight, distribución comercial ni monetización.

El propietario confirmó el registro con el **iPhone 18 Pro**, SDL **7.6.1** y el ID de desarrollo `1234` en la unidad original. EcoSync apareció en **Aplicaciones móviles** y SYNC mostró **EcoSync — Conectado**. En RPC **4.2**, el propietario verificó los cuatro campos de texto y los cambios dinámicos de navegación y medios simulados. SYNC cortó el texto antes del límite anunciado. Al elegir audio Bluetooth, EcoSync pareció pasar a HMI `BACKGROUND` y siguió registrado.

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
| `EcoSync/DrivingPreview.swift` | Vista previa, controles y límite de ancho en el iPhone |
| `EcoSync/AppleMusicNowPlaying.swift` | Autorización, metadatos y controles de la cola nativa de Música |
| `EcoSync/Info.plist` | Protocolos iAP publicados por SDL, modo de accesorio externo y descripción de acceso a red local |
| `EcoSyncTests/` | Pruebas unitarias con un transporte controlado |
| `Scripts/prepare-sdl.sh` | Instalación reproducible del SDK fijado |

El modo TCP usa la configuración de depuración del SDK y el ID de prueba `1234`. El modo físico usa la configuración iAP y muestra `1234` como **identificador de desarrollo no oficial**. El campo es editable y admite un ID autorizado para el ensayo. El uso personal y el valor `1234` no conceden autorización de Ford ni acceso de iOS al accesorio. El PoC desactiva el transporte secundario TCP de SDL, así que el modo físico permanece en iAP. No usa CoreBluetooth, Bonjour ni permisos de micrófono o ubicación. [Configuración iOS de SDL](https://smartdevicelink.com/en/guides/iOS/getting-started/sdk-configuration/), [privacidad de red local de Apple](https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy)

Cuando SDL confirma el registro, el adaptador lee versión RPC, datos de pantalla, plantillas, botones y diseños de menú cuando el sistema los anuncia. Espera a que el SDK esté listo y EcoSync tenga nivel HMI `FULL` antes de intentar `AddCommand`. Si la unidad anuncia diseños de menú o capacidades de pantalla y entrada compatibles con el menú de texto de SDL clásico, solicita **EcoSync — Conectado** como comando de texto y registra la respuesta. La selección genera un evento independiente. Versiones anteriores de SDL admiten comandos de menú de texto sin anunciar los diseños modernos. [Documentación oficial de SDL para iOS](https://smartdevicelink.com/en/guides/iOS/)

## Pantalla de conducción y audio (ECO-005)

La ruta sigue siendo simulada. Con los cuatro campos verificados, la pantalla muestra distancia y maniobra, calle, pista y artista. **SIM** identifica la navegación simulada. **Demo** en la pista identifica los medios de prueba. Con menos campos, el presentador conserva ambas secciones juntas cuando hay espacio. El límite inicial de 18 caracteres por renglón se puede ajustar entre 16 y 30 en el iPhone. Se aplica también el límite del campo anunciado por SYNC. La proyección real de caracteres depende del ancho de los glifos y del recorte de la unidad.

La bitácora registra la versión RPC, los campos, sus dimensiones, los límites usados, las plantillas, las capacidades gráficas, los botones y los RPC de navegación permitidos por la política actual. ECO-004 usa datos de pantalla de `RegisterAppInterface` en unidades antiguas y el reporte `DISPLAYS` de SDL cuando está disponible. El presentador exige HMI `FULL` y permiso para `Show`. Lee el contexto de `OnHMIStatus` para la ventana principal. En SDL iOS 7.6.1, la propiedad pública `SDLManager.systemContext` no refleja el estado que guarda el gestor interno. Un contexto explícito distinto de `MAIN` o una restricción de distracción activa bloquea el envío. Si la unidad con RPC 4.2 omite el contexto, se permite el texto de prueba solo con `DD_OFF` explícito y sin un último contexto bloqueante. La ausencia se registra como tal. Envía como máximo una solicitud cada dos segundos, descarta duplicados y conserva el estado más reciente al reconectar. La bitácora registra el contexto recibido, los motivos por los que se retuvo `Show`, el primer envío al SDK y su primera aceptación o los rechazos. Un rechazo pausa los envíos hasta que cambie el contexto, el permiso o la sesión.

### Registro SDL y Música

- **Sin medios** conserva el registro previo (`DEFAULT`, `isMediaApp=false`). **MEDIA · diagnóstico** requiere elegir **Apple Music** y conceder acceso desde la sección **Conducción simulada**. El SDK deriva `isMediaApp=true` del tipo `MEDIA`. Para comparar perfiles, pulsa **Desconectar**, espera a que termine el cierre, cambia el perfil y vuelve a conectar. El modo TCP sigue usando el perfil sin medios. [Guía de medios SDL](https://smartdevicelink.com/en/guides/iOS/displaying-a-user-interface/template-subscription-buttons/)
- **Apple Music** usa `MusicAuthorization` y `SystemMusicPlayer`. Lee pista, artista y estado de la cola nativa y observa cambios de cola y reproducción, incluidos los que comunica Música tras un cambio externo. **Reproducir/Pausar**, **Anterior** y **Siguiente** actúan sobre la cola existente. Si MusicKit no ofrece una entrada, el proveedor consulta `MPMusicPlayerController.systemMusicPlayer`, que también emite notificaciones de pista y estado. Siri y Apple Watch quedan por probar con el teléfono real. Los controles se deshabilitan cuando falta permiso o una pista. [SystemMusicPlayer](https://developer.apple.com/documentation/musickit/systemmusicplayer), [Media Player](https://developer.apple.com/documentation/mediaplayer/mpmusicplayercontroller/systemmusicplayer)
- El uso de Música exige permiso del usuario en iOS. Apple documenta MusicKit como servicio del App ID para su muestra de integración. Si Música no concede acceso o no entrega datos, verifica el permiso del usuario y el servicio MusicKit del identificador en Apple Developer. El proyecto declara `NSAppleMusicUsageDescription` y solicita acceso desde la interfaz. **Medios de prueba** sigue disponible con el perfil sin medios. [Autorización de Música](https://developer.apple.com/documentation/musickit/musicauthorization), [servicio MusicKit para un App ID](https://developer.apple.com/help/account/services/musickit)
- El registro `MEDIA`, la pista visible, **Ruta de audio iOS**, el estado de audio SDL y la fuente seleccionada en SYNC son observaciones distintas. EcoSync solo observa los tipos de salida de su sesión de iOS y no la activa. El audio de `SystemMusicPlayer` pertenece a Música. Sigue pendiente verificar si Ford muestra EcoSync como fuente y si alguna combinación mantiene HMI `FULL` durante la reproducción. [Ruta de audio de iOS](https://developer.apple.com/documentation/avfaudio/avaudiosession/currentroute)
- EcoSync conserva el manejo nativo de botones del Ford. El SDK informa los eventos que recibe. La integración cubre Música, con los datos de terceros fuera de alcance.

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

## Prueba gráfica manual (ECO-005-GFX)

El Ford del propietario anunció RPC **4.2**, imágenes **STATIC** y **DYNAMIC**, campos gráficos y varias plantillas. La pantalla dinámica de cuatro campos de texto ya se vio en la unidad física. El anuncio gráfico y una respuesta SDL aceptada son evidencia de protocolo. La imagen visible en la pantalla se verifica por separado.

**Prueba gráfica de SYNC** usa `SetDisplayLayout` de RPC 4.2, la carga `PutFile` mediante `SDLFileManager` y `Show.graphic`. Las flechas y el icono de música se dibujan localmente con Core Graphics. Los PNG propios son archivos dinámicos de SDL aunque el dibujo mostrado sea fijo. EcoSync lee los formatos y las dimensiones del campo `graphic`, usa como máximo 320 × 192 px conservando proporción y registra el tamaño real que envía. Si SYNC anuncia PNG sin resolución, se prueban 64 × 64 px para iconos y 192 × 96 px para el compuesto. Si la respuesta de la plantilla omite capacidades, la bitácora identifica cuándo se usa el anuncio inicial del registro. [Plantillas SDL](https://2406.smartdevicelink.com/en/guides/iOS/customizing-look-and-functionality/customizing-the-template/), [carga de archivos SDL](https://smartdevicelink.com/en/guides/iOS/other-sdl-features/uploading-images/)

La prueba solo envía imágenes por acción manual. El envío de texto habitual se pausa mientras la prueba controla la plantilla. EcoSync precarga los cinco iconos en serie y reutiliza los archivos al cambiar de icono. El compuesto captura los datos actuales en una sola imagen. Los permisos SDL, el estado HMI y las restricciones de distracción siguen aplicando.

### Procedimiento estacionado

1. Estaciona el EcoSport, aplica el freno y conecta el iPhone 18 Pro al USB de datos. Usa **Ford SYNC físico → Sin medios**, conecta y abre EcoSync desde **Aplicaciones móviles**. Comprueba que la pantalla de texto responde. Inicia la ruta simulada y usa **Medios de prueba** para que el PNG compuesto incluya pista y artista sin compartir datos personales.
2. Abre **Prueba gráfica de SYNC** y elige **GRAPHIC_WITH_TEXT**. Pulsa **Aplicar plantilla y precargar PNG**. Anota el código de `SetDisplayLayout`, formatos, dimensiones y tiempos de `PutFile`. Deja apagado **Incluir texto de conducción**, selecciona **Izquierda** y pulsa **Mostrar icono**. Marca **Se ve** o **No se ve** después de la respuesta y registra si aparece recorte, reescalado, parpadeo o pantalla vacía.
3. En la misma plantilla, activa **Incluir texto de conducción** y muestra otra vez **Izquierda**. Comprueba si la flecha, navegación y medios conviven. Selecciona **Derecha** y pulsa **Mostrar icono**. Comprueba que cambió la flecha y que la bitácora muestra otro `Show` sin otro `PutFile` para ese cambio.
4. Pulsa **Generar y mostrar PNG compuesto**. Revisa distancia, maniobra, calle, pista y artista en la imagen. Anota legibilidad y qué parte se recortó. El compuesto solo representa el momento en que se solicitó.
5. Pulsa **Restaurar pantalla de texto** y comprueba que vuelve el cuadro dinámico. Repite los pasos 2–4 con **TEXT_WITH_GRAPHIC** y después con **LARGE_GRAPHIC_ONLY**. En esta última prueba observa el icono y el compuesto, ya que la plantilla solo solicita el campo gráfico. Si el retorno falla, desconecta y vuelve a registrar EcoSync.
6. Para cada plantilla guarda el resultado de `PutFile`, `SetDisplayLayout` y `Show`, el estado HMI/contexto y la observación visual. Los tiempos de respuesta se miden en el iPhone. **Se ve** mide el tiempo desde el envío hasta tu confirmación e incluye la espera de la respuesta y tu reacción.

## Siguiente prueba con el Ford

### Comparar perfiles y audio con el vehículo estacionado

1. Estaciona el EcoSport, aplica el freno y verifica SYNC **2.3.18095**. Empieza con Bluetooth desactivado en el iPhone y conecta un cable de datos al puerto multimedia USB. En **Conducción simulada**, elige **Apple Music** y concede acceso.
2. En **Ford SYNC físico**, prueba **Sin medios**. Inicia una canción desde Música antes de abrir EcoSync en SYNC. Anota la fuente elegida por Ford, si el audio sigue sonando, HMI, contexto, estado de audio SDL y la ruta que informa iOS. Pausa la canción y vuelve a iniciar la reproducción desde el iPhone con EcoSync abierto en SYNC. Cambia de pista desde Música, Siri y Apple Watch si están disponibles y comprueba que permanece la sección de navegación.
3. Pulsa **Desconectar** y espera a que termine el cierre. Selecciona **MEDIA · diagnóstico**, vuelve a conectar y repite ambas secuencias. Busca EcoSync entre las fuentes de audio de Ford. Si aparece, selecciónala y registra si se oye Música, si cambia la ruta, qué estado de audio informa SDL y si la pantalla conserva HMI `FULL`. Un registro aceptado no demuestra que el audio haya cambiado de fuente.
4. Habilita Bluetooth con el cable USB conectado y repite los perfiles **Sin medios** y **MEDIA**. Selecciona **Audio Bluetooth** en el Ford como prueba separada y registra si cae a `BACKGROUND` mientras el registro sigue activo.
5. En cada caso, inicia la ruta simulada. Ajusta **Máximo por renglón** desde 18 si SYNC recorta texto. Registra el resultado de `Show` y comprueba que la pista y la ruta vuelven tras una reconexión.

| Cable y Bluetooth | Registro | Reproducción antes y después de abrir EcoSync | EcoSync como fuente |
| --- | --- | --- | --- |
| Solo USB | Sin medios | Pendiente | Anotar si aparece |
| Solo USB | MEDIA | Pendiente | Seleccionar si aparece |
| USB + Bluetooth | Sin medios | Pendiente | Anotar si aparece |
| USB + Bluetooth | MEDIA | Pendiente | Seleccionar si aparece |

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

- [x] ECO-005-GFX: 44 pruebas en Simulator. Un par TCP local con RPC 4.2 recibió PNG, las tres selecciones de plantilla, imágenes solas, imágenes con texto en las dos plantillas mixtas, compuestos y solicitudes de retorno a texto.
- [x] ECO-005: 41 pruebas en iPhone 17 Simulator, incluidas la selección de perfil, el límite de texto y los cambios de pista simulados por el cliente de prueba.
- [x] ECO-004: compilación y 32 pruebas en iPhone 17 Simulator con iOS 26.4.
- [x] Alcance de uso personal: compilación y 23 pruebas en iPhone 17 Simulator con iOS 26.4, incluidas las regresiones de descubrimiento y el rechazo del ID de desarrollo simulado.
- [x] Con el SDK real y un servidor local temporal de prueba del protocolo SDL se verificaron dos registros TCP, capacidades de prueba, aceptación y selección del menú, desconexión y nuevo registro. También se comprobó el manejo de un puerto TCP cerrado.
- [ ] Registro aceptado por SDL Core por TCP y capacidades anunciadas. Manticore solicitó inicio de sesión y la descarga de las imágenes oficiales para ejecutar Core localmente no terminó durante la validación.
- [ ] App visible en la HMI del emulador, menú aceptado y selección recibida.

### iPhone y vehículo

- [x] ECO-005-GFX: compilación firmada, instalación, apertura y 43 pruebas en el iPhone 18 Pro.
- [ ] ECO-005-GFX: imagen visible, dimensiones efectivas y tiempos de carga medidos en el Ford original.
- [x] ECO-005: compilación firmada, instalación, apertura y 40 pruebas en el iPhone 18 Pro. La consulta de MusicKit sin mostrar el diálogo de permiso pasó. iOS registró `ICError -7013` al consultar su almacén de cuentas. La reproducción autorizada real sigue pendiente.
- [x] ECO-004: compilación firmada, instalación, apertura y 31 pruebas en el iPhone 18 Pro con iOS 27.2.1.
- [x] Alcance de uso personal: compilación firmada, instalación local y apertura de EcoSync en el iPhone 18 Pro con iOS 27.2.1. Pasaron las 22 pruebas aplicables, incluida una consulta real a ExternalAccessory.
- [x] ECO-002 (histórico): compilación firmada y 21 pruebas en el iPhone 17 con iOS 27.2.1.
- [ ] Visibilidad y protocolos de la unidad original observados en **Accesorios detectados** con Bluetooth y USB.
- [ ] Transporte iAP abierto con la unidad original.
- [x] Registro con la unidad original y menú **EcoSync — Conectado**, confirmados por el propietario antes de ECO-004.
- [x] ECO-004: cuatro campos y cambios simultáneos visibles en la unidad original con RPC 4.2, según el propietario.
- [ ] ECO-005: autorización y metadatos de Música en el teléfono, eventos de Siri y Apple Watch, registro MEDIA, selección de fuente y coexistencia de audio en el Ford.
- [ ] Capacidades anunciadas capturadas, menú seleccionado si se admite, desconexión y nuevo registro comprobados.

La bitácora se mantiene en memoria durante la ejecución. Para un ensayo físico, guarda capturas de la etapa alcanzada, el código SDL y las capacidades anunciadas. El propietario confirmó la sesión SDL y la pantalla ECO-004. La coexistencia de audio con ECO-005 sigue pendiente.
