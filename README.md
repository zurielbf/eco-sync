# EcoSync

EcoSync reúne Apple Maps, Apple Music y la conexión SmartDeviceLink (SDL) en un iPhone para un **Ford EcoSport Impulse 2018** con unidad original **SYNC 3 2.3.18095**. El iPhone presenta el mapa y la reproducción. La pantalla original conserva su diseño de cuatro campos de texto y los controles físicos de Ford.

EcoSync es una aplicación privada de uso personal. Se instala directamente mediante firma de desarrollo en el **iPhone 18 Pro**. No se planean publicaciones en App Store, TestFlight, distribución comercial ni monetización.

El propietario confirmó el registro con el **iPhone 18 Pro**, SDL **7.6.1** y el ID de desarrollo `1234` en la unidad original. EcoSync apareció en **Aplicaciones móviles** y SYNC mostró **EcoSync — Conectado**. En RPC **4.2**, el propietario verificó los cuatro campos de texto y los cambios dinámicos de navegación y medios simulados. SYNC cortó el texto antes del límite anunciado. Al elegir audio Bluetooth, EcoSync pareció pasar a HMI `BACKGROUND` y siguió registrado.

## ECO-011-FIX-001 · Navegación nativa y respaldo de voz (compilación 12)

La segunda parte de la bitácora física contiene 6,099 eventos, 731 avances de ruta y 362 cambios de texto. Hubo 15 transiciones a `DD_ON` y 15 recuperaciones `DD_OFF`. EcoSync retuvo los envíos durante `DD_ON`, aun con HMI `FULL`, contexto `MAIN`, audio `AUDIBLE` y permiso general de `Show`. SYNC aceptó los 19 envíos que recibió en ese archivo. La primera parte, recuperada del iPhone, confirma dos registros `MEDIA` aceptados, sin tipos adicionales, con RPC 4.2, cuatro campos de texto y 15 plantillas. Las bitácoras de la compilación 11 no guardaron el anuncio de navegación ni la política detallada de los RPC nativos.

- **Registro.** EcoSync usa `MEDIA`, sin tipo adicional `NAVIGATION` y sin configuración de proyección. En RPC 4.2, `RegisterAppInterfaceResponse.hmiCapabilities.navigation` describe navegación integrada del vehículo, mientras `videoStreaming` anuncia una capacidad distinta. Por separado, `ShowConstantTBT` actualiza la pantalla de navegación y `UpdateTurnList` actualiza su lista de giros. Ambos existen en el SDK 7.6.1 desde RPC 2.0. La versión y esos anuncios por sí solos no establecen autorización Ford para la aplicación y su perfil. El servicio de navegación basado en App Services requiere RPC 5.1 o posterior. [ShowConstantTBT](https://smartdevicelink.com/en/docs/hmi/master/navigation/showconstanttbt/) · [UpdateTurnList](https://smartdevicelink.com/en/docs/hmi/master/navigation/updateturnlist/) · [Navegación y política OEM](https://2406.smartdevicelink.com/en/guides/iOS/video-streaming-for-navigation-apps/introduction/) · [App Services](https://smartdevicelink.com/en/guides/iOS/other-sdl-features/using-app-services/)
- **Permisos.** En 7.6.1, `isRPCNameAllowed` consulta el nivel HMI actual en la lista permitida. `isPermissionParameterAllowed` devuelve falso si falta el RPC, el permiso HMI o la lista de parámetros, si el parámetro no figura o si el usuario lo denegó. EcoSync lee las listas que llegan en `OnPermissionsChange`, aplica las actualizaciones por RPC y descarta la evidencia al desconectar. El diagnóstico distingue **Permitido**, **Denegado**, **Fuera de la lista** y **Sin datos**. Una denegación explícita de un campo lo excluye del texto. Los resultados ambiguos no habilitan envíos durante `DD_ON`. [SDK iOS 7.6.1, SDLPermissionManager](https://github.com/smartdevicelink/sdl_ios/blob/7.6.1/SmartDeviceLink/public/SDLPermissionManager.m) · [OnPermissionsChange](https://smartdevicelink.com/en/docs/iOS/master/Classes/SDLOnPermissionsChange/)
- **Conducción.** Falta evidencia de un canal visual autorizado para esta unidad con el perfil actual. Se conserva el bloqueo de texto durante `DD_ON`. El respaldo de voz del iPhone se activa de forma predeterminada durante la restricción del Ford y se puede desactivar en **Ajustes → Guía de voz**. Usa la misma maniobra vigente y deja que iOS controle la salida de audio. Navegar avisa que SYNC puede conservar el giro anterior durante el bloqueo. La app no puede limpiar ese texto mientras se retiene el envío. Al recuperar elegibilidad se envía el estado vigente, con el intervalo de cuatro segundos y la validación de frescura anterior.

**Comprobación física pendiente.** Inicia una nueva sesión con el Ford estacionado y conserva la bitácora desde el registro. Revisa los valores de navegación integrada, video y los permisos de `ShowConstantTBT` y `UpdateTurnList`. Con una ruta preparada y un pasajero que pueda observar la pantalla, comprueba que la voz permanece vigente en `DD_ON` y que SYNC recibe el estado vigente al volver a `DD_OFF`. El canal visual en movimiento requiere evidencia de autorización Ford y una comprobación en esa unidad.

## ECO-011 · Indicaciones en movimiento (compilación 11)

- **Pantalla SYNC.** El archivo físico del 14 de diciembre contiene 397 eventos y 55 actualizaciones de progreso. Durante unos 10 s de `DD_ON` hubo nueve actualizaciones de GPS procesadas y cero `Show`, con HMI `FULL`, contexto `MAIN` y permiso general `Show=true`. El primer `Show` tras `DD_OFF` fue aceptado. La aplicación retuvo los envíos durante `DD_ON`, por lo que esa ventana no contiene respuestas de Ford que validen o rechacen texto pasivo. El estado de distracción, el permiso para un nivel HMI y los campos negociados describen condiciones distintas. La documentación pública revisada no confirma autorización para `Show` pasivo durante `DD_ON` en este Ford RPC 4.2. EcoSync mantiene el bloqueo, conserva la guía hablada y reevalúa la posición vigente al recuperar el contexto autorizado. [Estado de distracción](https://smartdevicelink.com/en/docs/hmi/master/ui/ondriverdistraction/) · [Permisos SDL](https://smartdevicelink.com/en/docs/iOS/master/Classes/SDLPermissionManager/) · [Show](https://smartdevicelink.com/en/docs/iOS/master/Classes/SDLShow/)
- **Anclaje de maniobras.** Apple documenta geometría e instrucciones por tramo. En tres consultas actuales de MapKit, los giros descritos correspondieron al inicio del tramo al que se entra. La instrucción de llegada correspondió al destino. EcoSync conserva el índice original, incluidos tramos iniciales vacíos, y comprueba la continuidad del tramo al proyectar su inicio. La distancia sigue la geometría hasta el punto de la misma instrucción que aporta la calle y el giro. La lectura de una instrucción compuesta termina antes de la segunda acción. [MKRoute.Step](https://developer.apple.com/documentation/mapkit/mkroute/step)
- **Confirmación de cruces.** El código anterior podía confirmar un cruce con dos muestras y usar solo la última para dar por superado otro cruce cercano. Cada maniobra ahora requiere dos muestras que la hayan rebasado. Si dos proyecciones cercanas llevan a lados distintos del cruce, se espera una posición que las distinga. La voz se interrumpe si cambia el objetivo confirmado. La bitácora antigua registra una espera de confirmación, pero carece de los índices y la geometría de MapKit necesarios para atribuir la indicación concreta de ese trayecto.
- **Bitácora.** Se guardan revisión de ruta e índice para identificar cada maniobra en esa sesión, índice del tramo activo, índice de la siguiente maniobra, distancia, motivo de avance y categoría de la fuente del nombre. La política de pantalla registra la elegibilidad pasiva, permiso general y consultas por campo. Se guarda el resultado sanitizado de `Show` y si se espera otro texto, otro contexto o un reintento con espera. Se excluyen nombres de calles, instrucciones literales, coordenadas y geometría.

**Prueba física pendiente.** Antes de salir, prepara una ruta real con dos giros próximos y activa **Ajustes → Guía de voz**. Conecta el iPhone por USB y abre EcoSync en SYNC. Deja que un pasajero observe el giro anunciado y el que muestra la pantalla en cada cruce. Al volver a `DD_OFF` en un lugar seguro, verifica que la pantalla vuelve a la maniobra vigente con los estados de la bitácora.

## Conexión Multimedia predeterminada (compilación 10)

**Conectar a Ford** en Inicio y en Ajustes usa el registro **Multimedia** validado en la compilación 7. SDL 7.6.1 convierte `appHMIType=MEDIA` en `isMediaApplication=true`. El mismo perfil se usa al recuperar el transporte o volver a registrar la pantalla. Si falla el registro, EcoSync muestra el motivo y ofrece **Reintentar** con Multimedia. [Configuración del tipo de aplicación en SDL](https://smartdevicelink.com/en/guides/iOS/getting-started/integration-basics-ios/)

**Ajustes → Herramientas de desarrollo → Registro manual en Ford** permite elegir **Sin medios** para una comparación manual. La selección de prueba se guarda entre aperturas y se aplica al pulsar **Conectar con perfil de prueba**. La conexión habitual usa Multimedia aunque se haya guardado Sin medios para diagnóstico. El emulador TCP conserva su configuración sin medios.

El permiso de Apple Music habilita los metadatos y controles de EcoSync. El registro en SYNC puede iniciarse antes de conceder ese permiso. Conectar o reintentar no envía comandos de reproducción ni reemplaza la cola de `SystemMusicPlayer.shared`. La bitácora registra rechazos, transiciones HMI, audio SDL y ruta de audio iOS. Comprueba por separado en el Ford si se mantiene la reproducción y si los cambios de pista desde Siri y Apple Watch llegan a EcoSync.

## ECO-010-FIX-001 · Texto de registro en SYNC (compilación 9)

En la última observación del propietario, SYNC mostró el encabezado, el reloj, el botón Menú y solo una línea de navegación. Las pruebas gráficas previas no produjeron un icono visible. La auditoría encontró que el diseño experimental podía volver a solicitarse al reconectar y que EcoSync descartaba campos cuyo ancho anunciado era inferior a 13 caracteres. Ambas rutas podían reducir el texto enviado. Falta comparar el nuevo log de envío con lo que dibuja la unidad para confirmar qué ocurrió en esa sesión.

- En el Ford, la pantalla normal usa la plantilla de registro. Cuando SYNC anuncia los cuatro campos, se envían distancia y maniobra en `mainField1`, próxima calle en `mainField2`, título en `mainField3` y artista en `mainField4`. El log distingue los campos disponibles, los enviados o limpiados, la vigencia de la navegación y la presencia de metadatos sin guardar calles, títulos ni artistas.
- EcoSync retiró **EcoSync — Conectado** y comprueba si SDL permite eliminar ese comando antiguo en el contexto de uso. La app registra cero comandos y cero botones propios. El fabricante controla Menú y su ubicación. SDL documenta que algunas plantillas pueden ocultarlo con el menú vacío según el fabricante. No hay constancia de una plantilla en este Ford que lo oculte y conserve los cuatro renglones. Se conservan Atrás y la salida nativa. [Menú principal de SDL](https://smartdevicelink.com/en/guides/iOS/displaying-a-user-interface/main-menu/)
- La prueba gráfica física es temporal. Al terminar, fallar, salir de la vista, enviar la app al fondo o vencer el ensayo, EcoSync solicita volver al texto mediante un registro del mismo perfil. Si el contexto está bloqueado, la recuperación espera a un estado permitido. El primer envío normal vuelve a calcular el estado vigente y conserva el intervalo mínimo de cuatro segundos.
- La prueba de símbolos registra el valor sintético serializado por el SDK, la respuesta y la observación física por separado. Solo guarda como compatibles los símbolos confirmados en el campo probado, para el perfil y la plantilla calibrados de este Ford. La opción de uso en texto es explícita. El ensayo de dos renglones permite comparar fuentes y espacios. Los resultados del Ford quedan pendientes y los pictogramas de varios renglones quedan fuera de la pantalla normal.
- El diagnóstico registra los formatos de reloj de medios anunciados y el permiso de `SetMediaClockTimer`. El reloj de hora actual que se ve en el tablero no verifica un reloj de reproducción. La compilación 9 no envía un temporizador de medios. [SDLSetMediaClockTimer](https://smartdevicelink.com/en/docs/iOS/master/Classes/SDLSetMediaClockTimer/)

### Validación con el Ford estacionado

1. Con el EcoSport estacionado y el freno aplicado, abre la versión actual en el iPhone y conéctalo al USB de datos. Pulsa **Conectar a Ford** en Inicio, abre EcoSync desde **Aplicaciones móviles** en SYNC y confirma el perfil **Multimedia**, RPC **4.2**, HMI `FULL`, `DD_OFF` y permiso de `Show` en **Ajustes → Diagnóstico y bitácoras**. Anota el contexto informado por la unidad.
2. Autoriza Apple Music, inicia una canción con título y artista en Música y prepara una ruta real con una próxima maniobra y calle. Después de un envío de texto, cuenta los renglones visibles y verifica qué dato aparece en cada uno. Abre Menú si aparece, comprueba si el comando antiguo está ausente y vuelve con Atrás. Anota aparte si se ve un tiempo de reproducción o solamente la hora del tablero.
3. Si falta algún renglón, abre **Ajustes → Herramientas de desarrollo**, activa **El vehículo está estacionado** y, en **Texto de registro en SYNC**, pulsa **Volver a registrar y restaurar texto**. Si SYNC lo pide, selecciona EcoSync otra vez en **Aplicaciones móviles**. Guarda el número de **Renglones visibles** con **Registrar observación física**. Compara ese número con los campos anunciados y el envío de texto correlacionado.
4. En **Prueba aislada de símbolos**, elige `mainField1` para flechas y alternativas ASCII, y `mainField3` para notas. Prueba un carácter por envío, con al menos cuatro segundos entre envíos. Confirma un símbolo únicamente si aparece completo y correcto. Prueba bloques según el ancho y la codificación anunciados. En **Probar espacios y alineación**, compara `|W W  X|` y `|I I  X|` para comprobar si se conservan los espacios y se alinean las barras. Termina la prueba y restaura el texto antes de activar **Usar los símbolos confirmados si prefieres texto**.
5. Si repites un ensayo gráfico, registra primero la imagen como visible, parcial o ausente y espera que se recupere el texto. Revisa de nuevo los cuatro renglones con la ruta y Música activas. En MEDIA, registra por separado HMI, estado de audio SDL, salida iOS, fuente seleccionada en el Ford y si el audio se oye por las bocinas. La bitácora correspondiente está en **Ajustes → Diagnóstico y bitácoras**.

## ECO-010 · Evidencia física y fiabilidad de SYNC

### Bitácora física de compilación 7

Se analizó localmente la sesión de la unidad Ford original, recuperada del iPhone con CoreDevice. La muestra inicial de 6,540 eventos coincide con el informe del propietario. Contiene 977 actualizaciones de navegación, precisión horizontal mediana de 2.35 m, 44 respuestas de texto `SUCCESS` y dos registros MEDIA aceptados. Se registraron por separado HMI `FULL`, audio SDL `AUDIBLE` y salida iOS `USBAudio`. El log no identifica qué fuente eligió el Ford ni si salió sonido por las bocinas.

La sesión completa creció a 23,631 entradas distribuidas en tres archivos, con 3,091 actualizaciones, una mediana de 2.54 m sobre 3,786 muestras con precisión válida, 128 respuestas normales `SUCCESS` y cuatro registros MEDIA aceptados. No hubo rechazos de `Show` de texto registrados. Para medir `DD_ON`, se descartaron tramos que cruzaban una desconexión o un nuevo registro. Los tres tramos iniciales duraron 85, 110 y 232 s, con 84, 106 y 231 actualizaciones y cero `Show` de texto.

### Política de pantalla

`OnDriverDistraction` informa un estado de la HMI. `OnPermissionsChange` y `SDLPermissionManager` informan permisos de RPC y parámetros para el nivel HMI actual. La especificación general describe `Show` como actualización persistente de texto e imagen, con un mínimo de cuatro segundos y sin desplazamiento animado. Las capacidades de una plantilla se anuncian por separado. Las fuentes públicas revisadas no confirman una autorización específica para texto pasivo, `SetDisplayLayout`, `PutFile` o una plantilla especial durante `DD_ON` en el Ford RPC 4.2 probado. La ausencia de envíos durante esos tramos fue una decisión de EcoSync y no prueba un rechazo de Ford. [Estado de distracción SDL](https://smartdevicelink.com/en/docs/hmi/master/ui/ondriverdistraction/) · [Permisos SDL](https://smartdevicelink.com/en/docs/iOS/master/Classes/SDLPermissionManager/) · [SDLShow](https://smartdevicelink.com/en/docs/iOS/master/Classes/SDLShow/) · [Manual Ford AppLink](https://www.fordservicecontent.com/Ford_Content/Catalog/owner_information/2018-Ford-EcoSport-Owners-Manual-version-1_om_EN_US.pdf#page=355)

EcoSync conserva el bloqueo prudente, registra permiso y distracción por separado, y no modifica el perfil ni fuerza parámetros. Conserva el estado más reciente mientras el envío está retenido. Al volver a un contexto permitido, valida la vigencia del GPS, envía el estado actual y limpia el campo de maniobra anterior cuando corresponde. Si SYNC retiene el último texto mientras hay bloqueo, EcoSync no puede borrarlo mediante un RPC bloqueado. Usa **Ajustes → Guía de voz** para recibir indicaciones vigentes por la ruta de audio que el iPhone tenga disponible.

### Plantillas, formatos y símbolos

La prueba anterior leyó `SetDisplayLayout`, pero generaba siempre una imagen de registro de 185 × 185. En el Ford, `LARGE_GRAPHIC_ONLY` anunció 770 × 255 y `GRAPHIC_WITH_TEXT` anunció 370 × 250. Ambos `PutFile` fueron aceptados y ambos `Show` devolvieron `WARNINGS`. La imagen de `GRAPHIC_WITH_TEXT` no fue visible. El tamaño discrepante fue un defecto de la prueba. La causa de `WARNINGS` y de la falta de imagen continúa pendiente porque la compilación 7 omitía `info`.

La prueba ahora toma dimensiones y formatos dinámicos de `SetDisplayLayoutResponse` para cada plantilla. Genera PNG, BMP o JPEG opacos, con flecha blanca, borde y cuatro marcas de calibración. Si falta la resolución o el formato no aparece en la respuesta, omite la carga. Se aplica un límite local de 2,048 px por lado y 1,048,576 píxeles por imagen. Una respuesta aceptada permite registrar una observación física por separado. [Capacidades de pantalla SDL para RPC anteriores a 6.0](https://2406.smartdevicelink.com/en/guides/iOS/displaying-a-user-interface/adaptive-interface-capabilities/) · [SetDisplayLayoutResponse](https://smartdevicelink.com/en/docs/iOS/master/Classes/SDLSetDisplayLayoutResponse/)

El ensayo de símbolos envía una muestra explícita por vez en la plantilla de texto de registro, con el mismo límite de cuatro segundos. Registra lo que conserva el SDK en la solicitud correlacionada y, por separado, lo que el usuario vio. Omite candidatos que no caben o que la codificación anunciada no conserva. Se incluyen flechas, giros, notas, bloques y alternativas ASCII. La compilación 9 conserva las observaciones compatibles según el campo y perfil, como se describe arriba.

Los avisos y rechazos RPC guardan el código, correlación, duración e `info` sanitizado cuando está disponible. El destino del SDK 7.6.1 registra la severidad y el origen del formato documentado. Conserva términos técnicos permitidos y métricas breves, y omite contenido desconocido, credenciales, identificadores y datos de pantalla. [Formato de bitácora del SDK 7.6.1](https://github.com/smartdevicelink/sdl_ios/blob/7.6.1/SmartDeviceLink/public/SDLLogManager.m)

### Procedimiento anterior de la compilación 8

1. Estaciona el EcoSport, acciona el freno y deja el iPhone desbloqueado. Conéctalo al USB de datos y confirma SYNC **2.3.18095**, RPC **4.2**, HMI `FULL`, contexto visible y `DD_OFF` en **Ajustes → Diagnóstico y bitácoras**. Anota el perfil y el permiso de `Show`. Si el contexto se omite, anótalo y deja que EcoSync aplique su regla habitual de RPC 4.2.
2. En **Ajustes → Herramientas de desarrollo**, activa **El vehículo está estacionado**. Prueba primero **GRAPHIC_WITH_TEXT → PNG → Aplicar plantilla y cargar imagen**. Revisa que tanto la capacidad como `PutFile` indiquen 370 × 250 si el Ford vuelve a anunciar esa medida. Tras al menos cuatro segundos, pulsa **Enviar flecha a SYNC**. Anota si ves la flecha, el borde y las cuatro marcas. Guarda el resultado, `info` sanitizado y la correlación de `Show`.
3. Pulsa **Restaurar solo texto** y verifica los cuatro campos antes del siguiente formato. Repite por separado con **BMP** y **JPEG** si se anuncian, y con **LARGE_GRAPHIC_ONLY** si devuelve 770 × 255. Si se requiere un nuevo registro, confirma que vuelve el mismo perfil y que EcoSync está activo en SYNC.
4. Con el texto de registro restaurado, abre **Prueba aislada de símbolos**. Envía un candidato por vez, con al menos cuatro segundos entre envíos. Pulsa **Símbolo visible y correcto** solo cuando coincide el carácter entre corchetes. Registra por separado ausente, sustituido u omitido por codificación. Pulsa **Terminar prueba y restaurar texto**.
5. Para MEDIA, inicia una pista en Música con el vehículo detenido. Prueba primero **Sin medios** y luego **MEDIA · diagnóstico**, desconectando y esperando el cierre entre perfiles. Para cada perfil anota el registro, HMI, contexto, audio SDL, ruta iOS, fuente seleccionada en Ford y si se oye por las bocinas. Cambia o pausa la pista una vez con un control nativo. Comparte solo la bitácora correspondiente si deseas revisar la sesión.
6. Para validar recuperación durante conducción, configura una ruta y la guía de voz antes de salir. Deja las pruebas estacionadas cerradas y los controles al pasajero. Compara la bitácora antes y después de un cambio natural de `DD_ON` a `DD_OFF`, con una maniobra avanzada o GPS degradado. Confirma que el siguiente `Show` elegible contiene el estado actual.

## Experiencia automotriz en iPhone (ECO-009, compilación 7)

- **Inicio** presenta un perfil vectorial original de la EcoSport, el estado de conexión en lenguaje cotidiano y accesos a Casa, Trabajo y Favoritos. Configura los dos primeros buscando un lugar real. Para cambiarlos o eliminarlos, mantén presionado el acceso en el panel de destinos. Durante una ruta, Inicio muestra la siguiente maniobra, el tiempo de llegada, la distancia restante y el control para detener.
- **Navegar** usa MapKit a todo el ancho, búsqueda y recorte de cámara según la ruta seleccionada. La hoja nativa de tamaños mediano y grande reúne destinos, resultados y vista previa. La guía activa mantiene un panel compacto encima de la barra y el mapa visible. Se conserva la atribución de Apple. [Hojas de SwiftUI](https://developer.apple.com/documentation/swiftui/view-presentation)
- **Música** prioriza la portada, la tipografía y los controles. Los títulos largos se desplazan únicamente en el iPhone, con texto completo para los tamaños de accesibilidad y con Reducir movimiento. El reproductor compacto usa el accesorio nativo de la barra en iOS 26.1 o posterior, y un área segura en sistemas anteriores. Mantiene su avance en una vista independiente. [Accesorio de barra de pestañas](https://developer.apple.com/documentation/swiftui/view/tabviewbottomaccessory(isenabled:content:))
- **Ajustes** conserva la conexión, preferencias, diagnóstico, acceso a bitácoras y las herramientas existentes. El diseño utiliza superficies nativas claras y oscuras, azul eléctrico, una paleta grafito y marino, y rosa para Apple Music. El nuevo icono original usa una flecha y dos arcos de sincronización. La pantalla de lanzamiento usa un color del sistema sin espera artificial.
- **Conexión.** Se conserva la detección automática de accesorios expuestos por iOS. La conexión sigue siendo manual porque un protocolo compartido no identifica de forma fiable al Ford ni confirma que una sesión iAP/AppLink esté autorizada. Una futura conexión automática requiere una prueba fiable de elegibilidad del accesorio y control contra intentos repetidos. [External Accessory](https://developer.apple.com/documentation/externalaccessory)

### Biblioteca de Apple Music

Con permiso, la biblioteca muestra listas, álbumes, artistas y canciones disponibles mediante `MusicLibraryRequest`. Abrir un artista consulta sus canciones en la biblioteca. La búsqueda de MusicKit se limita a la biblioteca autorizada. **Recientes** solicita pistas del historial mediante el servicio de Apple, sujeto a la cuenta, la suscripción, la configuración del historial y la conexión. Una biblioteca vacía sigue siendo utilizable y la app informa si no puede consultar una colección. [Biblioteca MusicKit](https://developer.apple.com/documentation/musickit/musiclibraryrequest), [búsqueda](https://developer.apple.com/documentation/musickit/musiclibrarysearchrequest), [recientes](https://developer.apple.com/documentation/musickit/musicrecentlyplayedrequest)

Consultar la biblioteca no cambia la cola. Tocar explícitamente un elemento reproducible inicia ese contenido en `SystemMusicPlayer.shared`. La reproducción activa, la región, el catálogo y el permiso determinan qué contenido acepta Música. El servicio MusicKit del App ID debe estar habilitado para la integración correspondiente. [SystemMusicPlayer](https://developer.apple.com/documentation/musickit/systemmusicplayer), [servicio MusicKit para un App ID](https://developer.apple.com/help/account/services/musickit)

## Experiencia en iPhone y bitácoras (ECO-008)

- **Inicio** reúne la conexión Ford, la ruta actual, favoritos y el reproductor compacto.
- **Navegar** muestra un mapa nativo, búsqueda, rutas alternativas, distancia, tiempo y la próxima maniobra. La geometría y la posición solo viven en memoria. Favoritos y recientes guardan en preferencias privadas el nombre, la etiqueta de búsqueda y, cuando existe, una referencia de lugar para que Apple Maps vuelva a resolverlo.
- **Música** observa la cola nativa y presenta portada, estado, tiempos y búsqueda en la pista cuando el sistema entrega una duración y una posición válidas. Solo usa datos de Apple Music.
- **Ajustes** contiene conexión, navegación, voz, apariencia, diagnóstico y herramientas de desarrollo. El emulador SDL y las pruebas gráficas son herramientas técnicas. Las rutas y la música ficticias se usan exclusivamente en pruebas automatizadas.

La interfaz usa SwiftUI, símbolos SF, tipografía dinámica, superficies de sistema, grafito y acento azul eléctrico adaptado a la apariencia. Los cambios de tiempo de reproducción se actualizan en su propio indicador y el mapa conserva su cámara durante los cambios de progreso.

### Almacenamiento y privacidad

EcoSync crea automáticamente un archivo por lanzamiento en **Archivos → En mi iPhone → EcoSync → Logs** (`Documents/Logs/`). El nombre usa UTC, un sufijo de sesión y, al rotar, un número de parte. Cada línea JSON contiene hora ISO 8601, secuencia monotónica de la sesión, severidad, componente, ID de sesión, mensaje y métricas sanitizadas. Los archivos rotan cerca de 2 MiB. El límite total inicial es 128 MiB y se puede cambiar a 32, 64, 128 o 256 MiB. Al abrir una parte nueva se reserva espacio para ella y se retiran los archivos más antiguos cuando se alcanza ese presupuesto. [Compartir archivos locales en iOS](https://developer.apple.com/documentation/FileProvider#Share-files-locally)

`PersistentLog` serializa escrituras y lecturas en una cola de utilidad. Persiste cada línea, sincroniza errores importantes y vacía el archivo en segundo plano. Un fallo de escritura aparece en Diagnóstico y se reintenta con el siguiente evento elegible. El lector admite líneas finales incompletas. La app conserva los historiales recientes en memoria para consulta rápida. Un cierre abrupto puede perder eventos pendientes.

Los archivos excluyen coordenadas, destinos, títulos, artistas, credenciales, VIN, identificadores del dispositivo y cargas SDL sin filtrar. El GPS aporta precisión, antigüedad, avance, desviación y distancia a maniobra. El adaptador registra duración y correlación de llamadas propias y la correlación de respuestas expuestas por el SDK. El destino de bitácora de SDL 7.6.1 registra que hubo un aviso o error. El modelo del XCFramework es opaco para Swift y el texto del SDK puede contener datos privados, por lo que ese texto se descarta. Las bitácoras de iOS y los informes de cierre inesperado quedan fuera de la app.

**Ajustes → Compartir la última bitácora** abre directamente la hoja del sistema. En **Diagnóstico y bitácoras → Administrar bitácoras**, abre archivos, busca y filtra eventos, comparte una selección, exporta todos como ZIP a una carpeta elegida y elimina archivos. Las copias de exportación se preparan en caché privada y los archivos antiguos de esa caché se limpian al exportar de nuevo. [Selector de documentos de Apple](https://developer.apple.com/documentation/uikit/uidocumentpickerviewcontroller/init(forexporting:ascopy:))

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
| `EcoSync/EcoSyncApp.swift`, `EcoSync/ProductScreens.swift`, `EcoSync/MusicScreen.swift` | Navegación SwiftUI, diseño y reproducción en iPhone |
| `EcoSync/PersistentLog.swift`, `EcoSync/LogManagementView.swift`, `EcoSync/DiagnosticsView.swift` | Escritura, inspección, retención y exportación de diagnósticos |
| `EcoSync/ConnectionService.swift` | Estados, temporizador por etapa y bitácora compartida |
| `EcoSync/AccessoryDiscoveryService.swift` | Lectura de ExternalAccessory, observación de cambios y coincidencia con las declaraciones de la app |
| `EcoSync/SmartDeviceLinkSession.swift` | Adaptador de SDLManager, capacidades, menú, estados y envío de texto con `Show` |
| `EcoSync/DrivingData.swift`, `EcoSync/DrivingScreenPresenter.swift` | Proveedores inyectables, composición y ritmo de envío |
| `EcoSync/DrivingPreview.swift` | Vista previa de diagnóstico de SYNC y trazas |
| `EcoSync/MapKitNavigationProvider.swift`, `EcoSync/RouteProgress.swift`, `EcoSync/NavigationSetupView.swift` | Búsqueda y vista previa nativa, rutas, GPS, progreso y voz |
| `EcoSync/AppleMusicNowPlaying.swift` | Autorización, metadatos y controles de la cola nativa de Música |
| `EcoSync/Info.plist` | Protocolos iAP publicados por SDL, modo de accesorio externo y descripción de acceso a red local |
| `EcoSyncTests/`, `EcoSyncUITests/` | Regresiones, almacenamiento y capturas de las cuatro pestañas |
| `Scripts/prepare-sdl.sh` | Instalación reproducible del SDK fijado |

El modo TCP usa la configuración de depuración del SDK y el ID de prueba `1234`. El modo físico usa la configuración iAP y muestra `1234` como **identificador de desarrollo no oficial**. El campo es editable y admite un ID autorizado para el ensayo. El uso personal y el valor `1234` no conceden autorización de Ford ni acceso de iOS al accesorio. El PoC desactiva el transporte secundario TCP de SDL, así que el modo físico permanece en iAP. La ubicación se solicita por separado al activar las funciones de navegación. [Configuración iOS de SDL](https://smartdevicelink.com/en/guides/iOS/getting-started/sdk-configuration/), [privacidad de red local de Apple](https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy)

Cuando SDL confirma el registro, el adaptador lee versión RPC, datos de pantalla, plantillas, botones y diseños de menú cuando el sistema los anuncia. El comando de prueba **EcoSync — Conectado** se usó en la validación inicial y fue retirado en la compilación 9. [Documentación oficial de SDL para iOS](https://smartdevicelink.com/en/guides/iOS/)

## Pantalla de conducción y audio (ECO-005)

Con los cuatro campos verificados, la pantalla muestra distancia y maniobra, calle, pista y artista. Con menos campos, el presentador conserva ambas secciones juntas cuando hay espacio. El límite inicial de 18 caracteres por renglón se puede ajustar entre 16 y 30 en el iPhone. Se aplica también el límite del campo anunciado por SYNC. La proyección real de caracteres depende del ancho de los glifos y del recorte de la unidad.

Diagnóstico muestra versión RPC, campos, plantillas, capacidades gráficas y botones anunciados. La bitácora guarda versión, conteos, dimensiones de los campos de texto, estados y resultados seleccionados. ECO-004 usa datos de pantalla de `RegisterAppInterface` en unidades antiguas y el reporte `DISPLAYS` de SDL cuando está disponible. El presentador exige HMI `FULL` y permiso para `Show`. Lee el contexto de `OnHMIStatus` para la ventana principal. En SDL iOS 7.6.1, la propiedad pública `SDLManager.systemContext` no refleja el estado que guarda el gestor interno. Un contexto explícito distinto de `MAIN` o una restricción de distracción activa bloquea el envío. Si la unidad con RPC 4.2 omite el contexto, se permite el texto de prueba solo con `DD_OFF` explícito y sin un último contexto bloqueante. La ausencia se registra como tal. El SDK documenta un mínimo de cuatro segundos entre solicitudes `Show`. EcoSync comparte ese intervalo entre texto y pruebas gráficas. Conserva el último estado de navegación y música mientras hay una solicitud en curso o se cumple el intervalo. Descarta duplicados del último texto aceptado. Los fallos transitorios reintentan con espera creciente y el contenido más reciente. Un rechazo de autorización conserva el texto pendiente hasta recuperar un contexto, permiso o sesión válidos. [Documentación de SDLShow](https://2406.smartdevicelink.com/en/docs/iOS/master/Classes/#sdlshow)

### Registro SDL y Música

- **Multimedia** es el perfil habitual de Ford. **Sin medios** conserva el registro previo (`DEFAULT`, `isMediaApp=false`) exclusivamente para pruebas manuales. Para comparar, desconecta y espera el cierre antes de usar **Registro manual en Ford**. [Guía de medios SDL](https://smartdevicelink.com/en/guides/iOS/displaying-a-user-interface/template-subscription-buttons/)
- **Apple Music** usa `MusicAuthorization` y `SystemMusicPlayer`. Lee pista, artista y estado de la cola nativa y observa cambios de cola y reproducción, incluidos los que comunica Música tras un cambio externo. **Reproducir/Pausar**, **Anterior** y **Siguiente** actúan sobre la cola existente. Si MusicKit no ofrece una entrada, el proveedor consulta `MPMusicPlayerController.systemMusicPlayer`, que también emite notificaciones de pista y estado. Siri y Apple Watch quedan por probar con el teléfono real. Los controles se deshabilitan cuando falta permiso o una pista. [SystemMusicPlayer](https://developer.apple.com/documentation/musickit/systemmusicplayer), [Media Player](https://developer.apple.com/documentation/mediaplayer/mpmusicplayercontroller/systemmusicplayer)
- El uso de Música exige permiso del usuario en iOS. Apple documenta MusicKit como servicio del App ID para su muestra de integración. Si Música no concede acceso o no entrega datos, verifica el permiso del usuario y el servicio MusicKit del identificador en Apple Developer. El proyecto declara `NSAppleMusicUsageDescription` y solicita acceso desde la interfaz. [Autorización de Música](https://developer.apple.com/documentation/musickit/musicauthorization), [servicio MusicKit para un App ID](https://developer.apple.com/help/account/services/musickit)
- El registro `MEDIA`, la pista visible, **Ruta de audio iOS**, el estado de audio SDL y la fuente seleccionada en SYNC son observaciones distintas. EcoSync solo observa los tipos de salida de su sesión de iOS y no la activa. El audio de `SystemMusicPlayer` pertenece a Música. Sigue pendiente verificar si Ford muestra EcoSync como fuente y si alguna combinación mantiene HMI `FULL` durante la reproducción. [Ruta de audio de iOS](https://developer.apple.com/documentation/avfaudio/avaudiosession/currentroute)
- EcoSync conserva el manejo nativo de botones del Ford. El SDK informa los eventos que recibe. La integración cubre Música, con los datos de terceros fuera de alcance.

## Navegación con Apple Maps (ECO-006)

Abre **Navegar**. Busca un destino con el vehículo estacionado. EcoSync consulta Apple Maps mediante `MKLocalSearchCompleter` y `MKLocalSearch`, obtiene una ubicación actual y calcula rutas de automóvil con `MKDirections`. La vista previa muestra la geometría en un mapa nativo de Apple, estima distancia y tiempo, y permite elegir una alternativa si Apple la devuelve. Se pueden cancelar la búsqueda o la ruta y detener la navegación.

El seguimiento proyecta cada posición sobre la geometría, aplica límites de avance y retroceso plausibles y utiliza el rumbo cuando es fiable. Si dos tramos cercanos ofrecen posiciones de ruta diferentes, se retiene la instrucción cuando la evidencia es ambigua. La distancia a la maniobra y la distancia restante se calculan a lo largo de la ruta. La ETA distribuye el tiempo estimado de Apple sobre el tramo restante. Cada maniobra requiere dos observaciones que la hayan rebasado y la llegada requiere dos posiciones cercanas al final. Para dos giros próximos, el margen puede reducirse según la distancia entre cruces y la precisión de ambas muestras. Si Apple no devuelve una calle identificable, el segundo campo de SYNC queda vacío. Los giros y las indicaciones comunes de Apple en inglés se traducen con un conjunto limitado de expresiones y conservan los nombres de lugares. Una indicación desconocida conserva su punto y usa «Sigue la ruta» hasta confirmar el cruce.

El seguimiento descarta posiciones fuera de orden, de más de 12 segundos o con precisión horizontal peor de 35 m. Durante la adquisición inicial, permite confirmar una posición sobre la ruta aunque el auto ya esté a más de 35 m del origen de la vista previa. Para esa confirmación usa dos muestras consistentes con precisión de hasta 15 m o tres dentro del límite de 35 m. El rumbo y la velocidad complementan la proyección cuando están disponibles. Las muestras iniciales fuera del corredor no activan el recálculo. Después de confirmar una posición en ruta, el recálculo requiere varias muestras fuera del corredor y respeta al menos 45 segundos entre intentos. Tras dos recálculos sin avance confirmado, la app pide detener y volver a planear. La geometría de la ruta y las muestras de ubicación se mantienen en memoria durante la vista previa o la navegación. El uso finaliza al detener, cancelar o llegar.

### Diagnóstico GPS (ECO-006-FIX-001)

Abre **Ajustes → Diagnóstico y bitácoras → Diagnóstico GPS** para ver el permiso de iOS, la precisión autorizada y si están activos los servicios de ubicación. El panel muestra precisión horizontal, edad de la muestra, velocidad, validez del rumbo, tiempo desde el último callback, distancia perpendicular a la ruta y número de paso. EcoSync conserva la precisión y hora de la muestra usada para calcular la ruta. Al iniciar la guía se reinician los contadores para comparar esa muestra con los callbacks nuevos. «Posiciones GPS válidas» cuenta posiciones recientes y precisas aunque todavía no coincidan con la ruta. «Aceptadas para guiar» cuenta las que produjeron progreso o llegada. Los últimos 12 rechazos incluyen hora y motivo, incluso si la muestra era válida y aún faltaba confirmar posición o maniobra. La bitácora persiste métricas de GPS, sin coordenadas, destinos ni identificadores.

Core Location solicita la mejor precisión para navegación en modo automóvil, con el filtro de distancia desactivado para no exigir movimiento y sin pausas automáticas. iOS determina cuándo entrega muestras. EcoSync mantiene la solicitud activa durante una búsqueda de GPS para recuperar la guía cuando vuelvan las muestras fiables. **Ubicación aproximada** pide activar **Ubicación precisa** en Configuración. **Señal GPS débil** indica que no se ha obtenido una muestra fiable. **Ubicación desactualizada** indica que la posición o el flujo de muestras rebasó el límite de antigüedad. **Verificando posición** indica que aún falta asociar el GPS con la ruta o confirmar el paso. El panel indica la causa específica. [Filtro de distancia de Core Location](https://developer.apple.com/documentation/corelocation/cllocationmanager/distancefilter), [precisión autorizada](https://developer.apple.com/documentation/corelocation/cllocationmanager/accuracyauthorization)

### Sincronización GPS y SYNC (ECO-006-FIX-002)

Abre **Sincronización GPS y SYNC** para comparar la frecuencia de callbacks, edad de la última muestra aceptada, precisión, velocidad, avance, distancia a la maniobra y número de actualizaciones con las solicitudes y respuestas `Show`. **Trazas recientes** enlaza eventos por número de muestra, estado de navegación y solicitud. La vista conserva una ventana reciente en memoria. Las trazas se guardan también en la bitácora local sin coordenadas, destinos o pistas.

Si aumenta el avance pero no los envíos, revisa **Actualización pendiente** y HMI. Si hay envíos sin aceptación, revisa la respuesta de SDL. Una respuesta exitosa confirma la aceptación de la solicitud. La observación del texto en el Ford sigue siendo una comprobación física separada. A 100 km/h se recorren unos 111 m en cuatro segundos. La guía opcional de voz puede avisar entre actualizaciones de texto.

Configura la ruta, inicia una pista y abre este panel con el auto estacionado. En un tramo conocido con dos maniobras consecutivas, un pasajero puede observar si cambian el avance y los contadores. El pasajero puede cambiar de pista, bloquear y desbloquear el iPhone y regresar a EcoSync desde la pantalla del Ford. Al recuperar HMI `FULL` con contexto permitido debe aparecer el último estado elegible. Si el Ford conserva una distancia anterior, compara los contadores y el último `Show` aceptado. No anotes coordenadas ni destinos.

### Pantalla, voz y segundo plano

- SYNC conserva su pantalla de cuatro campos de texto, las políticas HMI, los límites de ancho, la actualización alternativa para RPC 4.2 y la cadencia de envíos. Si el GPS deja de ser fiable, la siguiente actualización autorizada muestra el estado en el primer campo, limpia el segundo y conserva los campos de Música. Si el HMI bloquea el envío, EcoSync tiene que esperar antes de reemplazar el último texto en pantalla. Los iconos gráficos permanecen en la prueba manual, pendientes de validación física.
- La voz es opcional y empieza desactivada. Usa una voz `es-MX` si está disponible. El umbral de aviso aumenta con la velocidad y se emite una sola indicación por maniobra. El sistema gestiona el audio y su atenuación en una sesión de voz separada. EcoSync evita iniciar avisos durante llamadas detectadas, cancela un aviso al comenzar una llamada y mantiene el audio fuera del enlace de llamada. La atenuación real de Música y el comportamiento por Bluetooth o USB requieren prueba física. [Sesión de voz de Apple](https://developer.apple.com/documentation/avfaudio/avspeechsynthesizer/usesapplicationaudiosession)
- EcoSync solicita ubicación **al usar la app**. Si se activa **Navegar con el iPhone bloqueado**, el seguimiento iniciado en primer plano puede continuar con el indicador de ubicación de iOS. El permiso «Siempre» no es necesario para este flujo. La continuidad depende de la señal y de iOS, y termina si el usuario fuerza el cierre. El estado HMI `BACKGROUND` del Ford es independiente y puede impedir que se actualice su pantalla. [Core Location en segundo plano](https://developer.apple.com/documentation/corelocation/cllocationmanager/allowsbackgroundlocationupdates)
- Los puntos de entrada para iniciar la planificación hacia un destino, detener la navegación y consultar la ETA quedan en el proveedor para integrarlos en el futuro con App Intents. EcoSync gestiona sus propias rutas. Las sesiones iniciadas directamente en Apple Maps, los atajos Siri y la app para Apple Watch quedan fuera de este flujo.

### Aviso de uso y datos de Apple Maps

El mapa se presenta en un control nativo de Apple con sus atribuciones. La navegación utiliza los datos temporalmente para la búsqueda y la ruta del usuario. El Ford recibe texto de maniobras y medios. La app muestra el aviso antes de iniciar la guía y conserva las indicaciones y señales de tránsito como referencia primaria.

> YOUR USE OF THIS REAL TIME ROUTE GUIDANCE APPLICATION IS AT YOUR SOLE RISK. LOCATION DATA MAY NOT BE ACCURATE.

[Apple Developer Program License Agreement](https://developer.apple.com/support/terms/apple-developer-program-license-agreement/)

### Primera prueba estacionada

Si ya concediste **Al usar la app** y activaste **Ubicación precisa**, prueba primero con esos ajustes. En **Diagnóstico GPS**, confirma la compilación actual y anota **GPS al calcular la ruta** antes de tocar **Iniciar navegación**. Después de iniciar, compara **Último callback**, **Última posición GPS válida**, **Posiciones GPS válidas** y **Aceptadas para guiar**. Si llegan posiciones válidas pero no aumenta el contador de guía, revisa **Distancia a la ruta** y el motivo más reciente. Si reaparece el texto anterior «Ubicación incierta», anota si aparece en el iPhone o en SYNC y el estado HMI mostrado en EcoSync.

1. Conecta el iPhone 18 Pro al Ford por el puerto multimedia USB y abre EcoSync desde **Aplicaciones móviles**. En el iPhone, abre **Navegar**, selecciona un destino público y concede ubicación al usar la app.
2. Con el auto detenido y a cielo abierto, activa **Ubicación precisa** para EcoSync. Elige un destino público, acepta el aviso, inicia la ruta y abre **Diagnóstico GPS**. Durante 30 segundos, anota la precisión horizontal, edad de la muestra, tiempo desde el callback, distancia a ruta, paso y contadores. Comprueba si **Navegación activa** se mantiene con el auto detenido, incluso si el rumbo no es válido.
3. Deja Música en reproducción y, mientras sigues estacionado, desactiva **Ubicación precisa** para EcoSync desde Configuración y vuelve a la app. Verifica **Ubicación aproximada** en el iPhone. Con HMI que permita `Show`, verifica que el Ford muestra el aviso una vez, limpia el segundo campo y conserva la pista y el artista. Reactiva **Ubicación precisa** y comprueba que la ruta se recupera sin seleccionarla otra vez.
4. Con **Navegar con el iPhone bloqueado** habilitado, bloquea y desbloquea el teléfono. Revisa el tiempo desde el callback y la recuperación. Detén la navegación y confirma que la recepción de GPS se detiene. La validación de giros, recálculos, llegada y voz con Música en movimiento queda pendiente de una prueba en carretera.

## Compilar y probar

```sh
xcodebuild -project EcoSync.xcodeproj -scheme EcoSync \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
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

## Diseño visual de conducción (ECO-007)

**Solo texto** es el modo inicial y conserva los cuatro campos probados en el Ford. Después de confirmar físicamente una flecha PNG, **Diseño visual en SYNC** puede usar las plantillas comprobadas. Prueba primero `LARGE_GRAPHIC_ONLY` si SYNC anuncia PNG en `graphic` con espacio suficiente. El compuesto usa una flecha grande, indicación y calle a la derecha, y una franja inferior con nota musical, pista, artista y tiempo. El modo **Gráfico y texto** prueba `GRAPHIC_WITH_TEXT` y `TEXT_WITH_GRAPHIC` en ese orden. En este modo SYNC decide la posición del icono y los campos. Con tres campos se conserva la maniobra, la pista y el artista. El tiempo se añade cuando caben el artista y ambos valores. Si el SDK o la prueba visual rechazan el diseño, EcoSync intenta la siguiente opción comprobada y solicita la plantilla de regreso anunciada. Si SYNC no la anuncia o no confirma el cambio, EcoSync cierra la sesión y vuelve a registrarse con el mismo transporte y perfil.

Los nueve pictogramas se dibujan localmente. El modo híbrido reutiliza PNG del icono. El compuesto crea imágenes estáticas según los cambios de conducción o música y usa tres nombres rotativos no persistentes. Se descarta una carga si la maniobra o la pista ya cambió, o si la distancia cercana se apartó más de 30 m. Los tiempos usan la posición de reproducción y la duración de Apple Music cuando ambas se conocen. El contador del reloj en el gráfico avanza en pasos de ocho segundos. [MusicKit playbackTime](https://developer.apple.com/documentation/musickit/musicplayer/playbacktime)

La vista **Diseño visual de conducción** permite simular el desplazamiento local en pasos de un segundo. En SYNC, los textos largos se recortan con elipsis y se envían cero cuadros de desplazamiento. `Show` prohíbe el desplazamiento animado y exige un mínimo de cuatro segundos entre solicitudes. Texto, gráficos y prueba manual comparten ese intervalo, los permisos SDL y las restricciones HMI. [SDLShow](https://smartdevicelink.com/en/docs/iOS/master/Classes/SDLShow/)

### Prueba histórica de la flecha (ECO-007-FIX-001)

El Ford anunció RPC **4.2**, un campo `graphic` de **185 × 185 px**, imágenes **STATIC / DYNAMIC** y formatos **BMP, JPEG y PNG**. El propietario observó cuatro campos de texto y siete `Show` aceptados. Sigue pendiente ver una imagen en la pantalla física. El registro por TCP de prueba aceptó PNG de **185 × 185 px**, referencias dinámicas y `Show` sin campos de texto en las tres plantillas. Esa prueba también confirmó el retorno al diseño de registro cuando el par no anunció una plantilla de texto.

La compilación 4 abortó en la cola iAP del SDK. El reporte del iPhone mostró `SDLSystemCapabilityManager sdl_displayLayoutResponse:` → `SDLTextAndGraphicManager sdl_displayCapabilityDidUpdate` → `SDLRPCStruct isEqualToRPC:` → `NSDictionary isEqualToDictionary:` → `__NSFastEnumerationMutationHandler`. EcoSync deja de llamar a `defaultMainWindowCapability` desde la cola principal y toma copias de valores en el callback del SDK. El getter de SDL 7.6.1 modifica `windowID` sobre la misma estructura que compara el SDK. El reporte queda local y no contiene un fallo de codificación PNG. [Simbolicación de Apple](https://developer.apple.com/documentation/xcode/adding-identifiable-symbol-names-to-a-crash-report), [código SDL 7.6.1](https://github.com/smartdevicelink/sdl_ios/blob/7.6.1/SmartDeviceLink/public/SDLSystemCapabilityManager.m)

1. Con el EcoSport estacionado, conecta el iPhone al USB de datos. Conecta con el perfil **Sin medios** en **Ajustes → Herramientas de desarrollo → Registro manual en Ford**, abre EcoSync en **Aplicaciones móviles** y confirma que aparecen los cuatro campos.
2. En **Ajustes → Herramientas de desarrollo**, abre **Prueba aislada de gráficos en SYNC**. Activa **El vehículo está estacionado**, elige **GRAPHIC_WITH_TEXT** y pulsa **Aplicar plantilla y cargar flecha PNG**. EcoSync revisa el estado del gestor de archivos y los permisos antes de solicitar la plantilla.
3. Espera la confirmación de `PutFile`. Pulsa **Enviar flecha a SYNC** una vez cumplido el intervalo de cuatro segundos desde el último `Show`. Comprueba visualmente la flecha grande blanca sobre fondo negro y marca **Sí se ve la flecha** o **No se ve la flecha**. La respuesta registra el nombre exacto, almacenamiento, estado HMI y los envíos del presentador. Solo el botón de observación registra la visibilidad física.
4. Pulsa **Restaurar solo texto** y espera a que vuelvan los cuatro campos. Cuando no haya plantilla de regreso anunciada, observa el nuevo registro en la bitácora y selecciona EcoSync en **Aplicaciones móviles** si el Ford lo requiere. Repite de forma independiente con **TEXT_WITH_GRAPHIC** y **LARGE_GRAPHIC_ONLY** si aparecen anunciadas. Considera una prueba posterior de JPEG o BMP si el PNG se acepta y sigue invisible. El diseño compuesto se habilita solo para plantillas con flecha confirmada en esta ejecución.

### Diagnóstico MEDIA

Haz un intento por separado con el mismo cable, iPhone y App ID. Autoriza Apple Music desde **Música**, desconecta **Sin medios** y espera el cierre completo. Pulsa **Conectar a Ford** para usar Multimedia. Revisa **Etapa multimedia**, la respuesta de `RegisterAppInterface` y el estado HMI, audio SDL y ruta iOS. Si el registro fue aceptado y SDL termina la preparación, busca EcoSync en la pantalla del Ford y revisa si aparece como fuente. **Audio audible en SDL** describe la notificación recibida. La fuente de reproducción se confirma escuchando y comprobando la selección en el Ford.

## Siguiente prueba con el Ford

### Comparar perfiles y audio con el vehículo estacionado

1. Estaciona el EcoSport, aplica el freno y verifica SYNC **2.3.18095**. Empieza con Bluetooth desactivado en el iPhone y conecta un cable de datos al puerto multimedia USB. En la pestaña **Música**, concede acceso.
2. En **Ford SYNC físico**, prueba **Sin medios** desde **Registro manual en Ford**. Inicia una canción desde Música antes de abrir EcoSync en SYNC. Anota la fuente elegida por Ford, si el audio sigue sonando, HMI, contexto, estado de audio SDL y la ruta que informa iOS. Pausa la canción y vuelve a iniciar la reproducción desde el iPhone con EcoSync abierto en SYNC. Cambia de pista desde Música, Siri y Apple Watch si están disponibles y comprueba que permanece la sección de navegación.
3. Pulsa **Desconectar** y espera a que termine el cierre. Pulsa **Conectar a Ford** para usar Multimedia y repite ambas secuencias. Busca EcoSync entre las fuentes de audio de Ford. Si aparece, selecciónala y registra si se oye Música, si cambia la ruta, qué estado de audio informa SDL y si la pantalla conserva HMI `FULL`.
4. Habilita Bluetooth con el cable USB conectado y repite los perfiles **Sin medios** y **MEDIA**. Selecciona **Audio Bluetooth** en el Ford como prueba separada y registra si cae a `BACKGROUND` mientras el registro sigue activo.
5. En cada caso, inicia una ruta real a un destino público. Ajusta **Caracteres por renglón** desde 18 en **Ajustes → Pantalla** si SYNC recorta texto. Registra el resultado de `Show` y comprueba que la pista y la ruta vuelven tras una reconexión.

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
2. Con el iPhone desbloqueado, conecta un cable USB de datos al puerto multimedia del Ford. Abre EcoSync, revisa el ID en **Ajustes → Conexión Ford SYNC** y pulsa **Conectar a Ford**. EcoSync propone `1234` como ID de desarrollo no oficial. Úsalo cuando la política del equipo permita pruebas de desarrollo. Si Ford exige un ID autorizado o habilitar una política de prueba para esta unidad, cumple ese requisito antes del ensayo. Si SYNC devuelve un rechazo de registro, EcoSync muestra el código SDL recibido. [Manual Ford EcoSport 2018, SYNC 3 y AppLink](https://www.fordservicecontent.com/Ford_Content/Catalog/owner_information/2018-Ford-EcoSport-Owners-Manual-version-1_om_EN_US.pdf#page=377), [configuración de IDs SDL](https://smartdevicelink.com/en/guides/iOS/getting-started/sdk-configuration/)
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

Para reproducir las pruebas automatizadas y generar las capturas de pantallas y estados en el resultado de Xcode:

```sh
xcodebuild -scheme EcoSync -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
  -parallel-testing-enabled NO -resultBundlePath /tmp/EcoSync.xcresult test
xcrun xcresulttool export attachments --path /tmp/EcoSync.xcresult \
  --output-path /tmp/EcoSync-capturas --filter '*.png'
```

### Simulator y emulador

- [x] ECO-010, compilación 8. Pasaron 101 pruebas de la app en iPhone 17 Simulator y cinco pruebas de interfaz en iPhone 17 Pro Simulator. Incluyen recuperación tras 232 s con DD_ON, bloqueo por permiso independiente, texto de GPS vencido, tamaños y formatos de imagen, síntomas de codificación y saneamiento de avisos.
- [x] ECO-010-FIX-001, compilación 9. Pasaron 105 pruebas de la app y cinco de interfaz en iPhone 17 Pro Simulator, incluidas asignación de campos angostos, calibración persistente, recuperación y límite de `Show`.
- [x] Multimedia predeterminada, compilación 10. Pasaron 106 pruebas de la app y cinco de interfaz. Las pruebas verifican los parámetros de registro SDL, la preferencia de prueba tras reiniciar, el rechazo y los caminos de reintento y reconexión.
- [x] ECO-011, compilación 11. Pasaron 112 pruebas de la app y cinco de interfaz en el simulador iPhone 17, con casos de cruces consecutivos, giros próximos, tramos iniciales vacíos, deriva, sobrepaso y recálculo.
- [x] ECO-011-FIX-001, compilación 12. Pasaron 114 pruebas de la app y cinco de interfaz en el simulador iPhone 17. Se verificaron lectura de permisos, exclusión del campo denegado, respaldo de voz y recuperación del texto.

- [x] ECO-009, compilación 7. Pasaron 97 pruebas de la app y cinco de interfaz en iPhone 17 Pro Simulator con iOS 26.4. Las capturas usan el viewport de 1206 × 2622 del dispositivo objetivo. El Simulator instalado no admite ejecutar el modelo iPhone 18 Pro. Los estados de Ford conectado, ruta y reproducción usan datos aislados de prueba.

- [x] ECO-008, compilación 6: 95 pruebas unitarias y 3 de interfaz en iPhone 17 Simulator con iOS 26.4. Se capturaron las cuatro pestañas en claro y oscuro y se comprobó la apertura de una bitácora persistida desde Ajustes.
- [x] ECO-007-FIX-001, compilación 5: 87 pruebas en iPhone 17 Simulator. El par TCP local confirmó las tres plantillas, el PNG dinámico exacto y la restauración mediante nuevo registro.
- [x] ECO-007, compilación 4: 81 pruebas en iPhone 17 Simulator. Se verificaron la generación de PNG, la selección de diseño, la cadencia y el desplazamiento local.
- [x] ECO-006-FIX-002, compilación 3: 75 pruebas en iPhone 17 Simulator. La traza de carretera inyectó 1 callback/s a 100 km/h, con una actualización de navegación por muestra y un Show como máximo cada cuatro segundos.
- [x] ECO-006-FIX-001, compilación 2: 66 pruebas en iPhone 17 Simulator, incluidas adquisición con coche detenido, precisión insuficiente, muestras antiguas, proyección, recuperación y limpieza del segundo campo.
- [x] ECO-006: 56 pruebas en iPhone 17 Simulator. Una prueba de red separada obtuvo tres rutas de automóvil para un lugar público mediante Apple Maps. La primera ruta devolvió 79 puntos de geometría y 10 maniobras procesadas.
- [x] ECO-005-GFX: 44 pruebas en Simulator. Un par TCP local con RPC 4.2 recibió PNG, las tres selecciones de plantilla, imágenes solas, imágenes con texto en las dos plantillas mixtas, compuestos y solicitudes de retorno a texto.
- [x] ECO-005: 41 pruebas en iPhone 17 Simulator, incluidas la selección de perfil, el límite de texto y los cambios de pista simulados por el cliente de prueba.
- [x] ECO-004: compilación y 32 pruebas en iPhone 17 Simulator con iOS 26.4.
- [x] Alcance de uso personal: compilación y 23 pruebas en iPhone 17 Simulator con iOS 26.4, incluidas las regresiones de descubrimiento y el rechazo del ID de desarrollo simulado.
- [x] Con el SDK real y un servidor local temporal de prueba del protocolo SDL se verificaron dos registros TCP, capacidades de prueba, aceptación y selección del menú, desconexión y nuevo registro. También se comprobó el manejo de un puerto TCP cerrado.
- [ ] Registro aceptado por SDL Core por TCP y capacidades anunciadas. Manticore solicitó inicio de sesión y la descarga de las imágenes oficiales para ejecutar Core localmente no terminó durante la validación.
- [ ] App visible en la HMI del emulador, menú aceptado y selección recibida.

### iPhone y vehículo

- [x] ECO-010, compilación 8. Compilación firmada, instalación, apertura y nuevo archivo en `Documents/Logs/` en el iPhone 18 Pro.
- [x] ECO-010-FIX-001, compilación 9. Firma verificada, app instalada y abierta en el iPhone 18 Pro. Se comprobó un nuevo archivo en `Documents/Logs/`.
- [x] Multimedia predeterminada, compilación 10. Firma verificada, app instalada y abierta en el iPhone 18 Pro. Se comprobó un nuevo archivo en `Documents/Logs/`.
- [x] ECO-011, compilación 11. Firma verificada, app instalada y abierta en el iPhone 18 Pro. Se comprobó un nuevo archivo en `Documents/Logs/`.
- [x] ECO-011-FIX-001, compilación 12. Firma verificada, app instalada y abierta en el iPhone 18 Pro. CoreDevice confirmó la versión instalada.
- [ ] ECO-011-FIX-001. Comprobar físicamente el respaldo de voz, la recuperación del texto y los anuncios de navegación y permisos registrados por la compilación 12.
- [ ] ECO-011. Validar con el Ford dos giros próximos, voz durante `DD_ON` y recuperación de la indicación vigente al volver a `DD_OFF`.
- [ ] ECO-010-FIX-001. Confirmar los cuatro renglones simultáneos, Menú y Atrás, símbolos visibles y recuperación física de la plantilla de registro en el Ford.
- [ ] ECO-010. Validar en el Ford las imágenes a resolución nativa, cada símbolo visible, la recuperación física tras DD_ON y el sonido por las bocinas.

- [x] ECO-009, compilación 7. Compilación firmada, instalación y apertura en iPhone 18 Pro con iOS 27.2.1. CoreDevice confirmó acceso a las bitácoras de EcoSync tras el arranque.
- [ ] ECO-009. Confirmar biblioteca e historial con una cuenta autorizada, selección de música en la cola compartida y reproducción al navegar. Repetir el registro y el audio con la unidad Ford original.

- [x] ECO-008, compilación 6: compilación firmada, instalación y apertura en iPhone 18 Pro con iOS 27.2.1. CoreDevice confirmó un archivo de la nueva sesión en `Documents/Logs/`.
- [ ] ECO-008: autorizar Apple Music en el teléfono y comprobar portada y control de la cola con SYNC físico, la selección de fuente MEDIA y los cambios iniciados fuera de EcoSync. Volver a verificar las rutas y el GPS real con esta compilación.
- [x] ECO-007-FIX-001, compilación 5: revisión del informe de fallo del iPhone, compilación firmada, instalación, apertura y 86 pruebas en el iPhone 18 Pro.
- [ ] ECO-007-FIX-001: flecha visible y etapa exacta de MEDIA en el Ford.
- [x] ECO-007, compilación 4: compilación firmada, instalación, apertura y 80 pruebas en el iPhone 18 Pro.
- [ ] ECO-007: legibilidad del gráfico compuesto e híbrido, tiempo real de Apple Music y reconexión del diseño visible en el EcoSport.
- [x] ECO-006-FIX-002, compilación 3: compilación firmada y 74 pruebas en el iPhone 18 Pro. Las pruebas de conducción inyectaron muestras y respuestas SDL.
- [ ] ECO-006-FIX-002: cadencia de GPS y actualización de texto en movimiento, más recuperación al volver a HMI FULL en el EcoSport.
- [x] ECO-006-FIX-001, compilación 2: compilación firmada, instalación, apertura y 65 pruebas en el iPhone 18 Pro. Las pruebas del GPS inyectaron muestras.
- [x] El propietario observó títulos y artistas reales de Música en los cuatro campos del Ford durante la prueba de ECO-006.
- [ ] ECO-006-FIX-001: valores de GPS en vivo con el EcoSport y comprobación de que SYNC limpia el segundo campo durante un fallo.
- [x] ECO-006: compilación firmada, instalación, apertura y 55 pruebas en el iPhone 18 Pro.
- [ ] ECO-006: ubicación real con permiso, continuidad con pantalla bloqueada, guía de voz y texto GPS en el Ford. Los recálculos y la llegada siguen pendientes en carretera.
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

Para un ensayo físico, comparte la bitácora de la sesión o registra la etapa alcanzada, el código SDL y las capacidades anunciadas. El propietario confirmó la sesión SDL y la pantalla ECO-004. La coexistencia de audio con ECO-005 sigue pendiente.
