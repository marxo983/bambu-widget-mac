# Capa

Un widget de macOS para tu impresora Bambu Lab: avance, tiempo restante y la última foto de la pieza.

Tiene dos partes que se instalan juntas:

- **La app Capa**, que vive en la barra de menús. Se conecta a la impresora por tu red local, lee su estado y toma una foto de su cámara cada pocos minutos.
- **El widget**, que solo dibuja lo que la app dejó listo. Hay dos: *Impresión 3D* (estado con foto) y *Cámara de la impresora* (la foto a todo el widget), cada uno en tamaño pequeño, mediano y grande.

Capa solo lee: nunca le envía órdenes a la impresora. Tampoco usa la nube de Bambu ni tu cuenta.

## Instalar

Abre Terminal y ejecuta:

```
git clone https://github.com/marxo983/bambu-widget-mac.git
cd bambu-widget-mac
bash Instalar.command
```

Si descargaste el ZIP desde GitHub en lugar de clonar: abre Terminal, escribe `bash` seguido de un espacio, arrastra `Instalar.command` a la ventana y pulsa Intro. Con doble clic no abre, porque el archivo llega sin permiso de ejecución.

El instalador compila la app en tu Mac, la copia a Aplicaciones y la abre. Tarda un par de minutos.

Si faltan las herramientas de línea de comandos de Apple, se abre una ventana de macOS para instalarlas (son gratis). Cuando termine, ejecuta el instalador otra vez.

Si algo falla al compilar, el instalador copia la lista de errores al portapapeles: pégala en un issue del repositorio.

## Conectar la impresora

Necesitas dos datos de la pantalla de la impresora:

- **Dirección IP:** Ajustes › Red.
- **Código de acceso:** Ajustes › Solo LAN (LAN Only Mode). Basta con leerlo; no hay que activar ese modo.

En la ventana de Capa:

1. Pulsa **Buscar en la red** y elige tu impresora, o escribe la dirección IP a mano.
2. Escribe el código de acceso.
3. Pulsa **Conectar**.

La primera vez, macOS pregunta si Capa puede buscar dispositivos en tu red local. Elige **Permitir**.

La impresora puede seguir conectada a la nube de Bambu y a Bambu Studio como siempre: no hace falta activar el modo LAN ni el modo desarrollador.

## Poner el widget

Clic derecho en el escritorio › **Editar widgets** › busca **Capa** y arrastra el tamaño que quieras.

Capa tiene que estar abierta para que el widget se actualice. En la ventana de Capa puedes activar **Abrir Capa al iniciar sesión**.

## Si el widget no aparece

Algunas versiones de macOS solo muestran widgets de apps firmadas con un certificado de desarrollador de Apple. El certificado es gratis, pero se crea desde Xcode:

1. Instala **Xcode** desde el App Store y ábrelo una vez.
2. En Xcode: **Settings › Accounts › +**, e inicia sesión con tu Apple ID.
3. Selecciona tu cuenta, pulsa **Manage Certificates…**, luego **+ › Apple Development**.
4. Cierra Xcode y vuelve a ejecutar `Instalar.command`. El instalador detecta el certificado y firma con él.

Mientras tanto funciona la **tarjeta del escritorio**: en el menú de Capa, activa *Tarjeta en el escritorio*. Tiene el mismo diseño, se puede arrastrar y cambia de tamaño con clic derecho.

Para ver qué está pasando, ejecuta el instalador desde Terminal con `--diagnostico` al final (por ejemplo `bash Instalar.command --diagnostico` dentro de esta carpeta). El resultado se copia al portapapeles y no incluye el código de acceso. El instalador oculta los nombres de tus certificados, tu nombre de usuario y los nombres de la impresora y del archivo; aun así, léelo antes de pegarlo en un sitio público.

## Problemas comunes

| Lo que ves | Qué revisar |
| --- | --- |
| «No encuentro la impresora en la red» | Que la impresora esté encendida y en la misma red Wi-Fi. En Ajustes del Sistema › Privacidad y seguridad › Red local, que Capa esté activada. |
| «La impresora no aceptó el código de acceso» | El código cambia si restableces la red de la impresora. Vuelve a leerlo en su pantalla. |
| «Conectada, pero la impresora no envía datos» | Borra el número de serie en Capa y pulsa Conectar: se detecta solo. |
| La foto sale negra | La cámara de la A1 no ve en la oscuridad: enciende la luz de la impresora o del cuarto. |
| El widget va atrasado | macOS limita cuántas veces al día se recarga un widget. La cuenta regresiva avanza sola cada minuto; la foto y la capa llegan cuando el sistema lo permite. La tarjeta del escritorio no tiene ese límite. |

## Fotos

Las fotos funcionan con las series A1 y P1, que entregan imágenes sueltas por la red local. Las series X1, H2 y P2S usan otro sistema de video que Capa no lee; en esos modelos el widget muestra solo el estado.

Si activas **Guardar una copia de cada foto**, quedan en `Imágenes/Capa`, una carpeta por impresión, a resolución completa. Sirven para armar un timelapse.

## Dónde guarda las cosas

- Ajustes (incluido el código de acceso, con permisos solo para tu usuario): `~/Library/Application Support/Capa/ajustes.json`
- Estado y foto que lee el widget: `~/Library/Application Support/Capa/Shared/`

## Desinstalar

Ejecuta el instalador desde Terminal con `--desinstalar` al final.

## Licencia

Copyright © 2026 Marco Ortiz. Capa es software libre bajo la licencia GPL-3.0; el texto completo está en `LICENSE`.

## Créditos

El protocolo local de las impresoras está documentado por los proyectos comunitarios [ha-bambulab](https://github.com/greghesp/ha-bambulab) y [OpenBambuAPI](https://github.com/Doridian/OpenBambuAPI). Capa no está afiliada a Bambu Lab.
