# Capa — a macOS desktop widget for Bambu Lab printers

Capa puts your print on the desktop: progress, time remaining, and the latest photo from the printer's camera, in a native macOS widget.

![The Capa window showing a preview of the medium widget](docs/app-window.png)

It has two parts that install together:

- **The Capa app** lives in the menu bar. It talks to the printer over your local network, reads its status, and takes a camera snapshot every few minutes while a print is running.
- **The widgets** only draw what the app has saved. There are two, each in small, medium and large: *Impresión 3D* (status with photo) and *Cámara de la impresora* (the photo edge to edge, with progress on top).

Capa is read-only. The only message it sends to the printer is a request for its current status. It does not use the Bambu cloud or your Bambu account.

The interface is in Spanish for now.

![Design mockup of the three widget sizes and several states](docs/design-overview.png)

*Design mockup. The camera image in it is an illustration.*

## Status

This is an early release. It has been built and run on one setup: macOS 27.3 on Apple silicon with a Bambu Lab A1. Other printers and macOS versions are untested.

## Requirements

- macOS 14 (Sonoma) or later
- Apple's Command Line Tools (`xcode-select --install`). Full Xcode is not needed to build.
- A Bambu Lab printer on the same network as the Mac

## Install

```
git clone https://github.com/marxo983/bambu-widget-mac.git
cd bambu-widget-mac
bash Instalar.command
```

The installer compiles the app and the widget on your Mac, signs them, copies `Capa.app` to Applications and opens it. Its messages are in Spanish. `bash install.sh` runs the same installer.

If you download the ZIP instead of cloning, run the installer the same way, with `bash`. Double-clicking `Instalar.command` does not work, because the file arrives without execute permission.

If compilation fails, the installer copies the list of errors to the clipboard. Paste it into an issue.

## Connect your printer

You need the printer's IP address and its access code. On the A1 touchscreen:

- **IP address:** Settings › Network
- **Access code:** Settings › LAN Only Mode. Read the code there; you do not need to turn LAN Only Mode on.

In the Capa window, press **Buscar en la red** to find the printer, or type the IP address. Type the access code and press **Conectar**. The serial number is detected automatically.

The first time, macOS asks whether Capa may find devices on your local network. Choose **Allow**.

The printer can stay connected to the Bambu cloud and Bambu Studio. LAN Only Mode and Developer Mode are not required.

## Add the widget

Right-click the desktop, choose **Edit Widgets**, search for **Capa**, and drag the size you want.

Capa has to be running for the widget to update. You can turn on **Abrir Capa al iniciar sesión** in the Capa window.

## If the widget does not show up

Recent versions of macOS may not show widgets from apps that are only signed locally. The installer uses an **Apple Development** certificate when it finds one in your keychain. The certificate is free, but it is created from Xcode:

1. Install Xcode from the App Store and open it once.
2. In Xcode, go to Settings › Accounts, press **+** and sign in with your Apple ID.
3. Select the account, press **Manage Certificates…**, then **+ › Apple Development**.
4. Run the installer again.

Until then, Capa has a floating desktop card with the same design: in the Capa menu, turn on **Tarjeta en el escritorio**.

To collect information about what is going wrong, run:

```
bash Instalar.command --diagnostico
```

The output is copied to the clipboard. It does not include the access code. The installer hides your certificate names, your user name, the printer name and the name of the file being printed, but read the output before you post it anywhere public.

## Troubleshooting

| What you see | What to check |
| --- | --- |
| «No encuentro la impresora en la red» | The printer is on and on the same Wi-Fi network. In System Settings › Privacy & Security › Local Network, Capa is enabled. |
| «La impresora no aceptó el código de acceso» | The access code changes when you reset the printer's network settings. Read it again on the printer. |
| «Conectada, pero la impresora no envía datos» | Clear the serial number field in Capa and press Conectar. It is detected automatically. |
| The photo is black | The A1 camera cannot see in the dark. Turn on the printer light or the room light. |
| The widget lags behind | macOS limits how often a widget reloads. The countdown advances by itself every minute; the photo and layer arrive when the system allows it. The desktop card has no such limit. |

## How it works

- **Status** comes from the printer's local MQTT service (port 8883, TLS). The A1 sends a full status once and then only the fields that change, so Capa merges every message into what it already knows.
- **Photos** come from the camera service on port 6000, which the A1 and P1 series use to send single JPEG frames. Capa opens a connection, takes one frame and closes it.
- **The widget** cannot reach the network. The app writes the status and a reduced copy of the photo to `~/Library/Application Support/Capa/Shared/`, and the sandboxed widget is allowed to read only that folder.
- **Discovery** listens for the announcements Bambu printers broadcast on UDP port 2021, for a few seconds at a time.
- **Photo archive** is optional. With **Guardar una copia de cada foto** turned on, full-resolution photos are saved to `Pictures/Capa`, one folder per print.

## Privacy and security

- Everything stays on your local network. Capa makes no connections to the internet.
- Before sending the access code, Capa checks that the printer's TLS certificate is signed by Bambu Lab and matches the serial number. If that check cannot be made, it remembers the certificate from the first successful connection and refuses any other.
- Settings, including the access code, are stored in `~/Library/Application Support/Capa/ajustes.json`, readable only by your user.

## Limitations

- Photos work with the A1 and P1 series. The X1, H2 and P2S series use a different video system that Capa does not read; on those models the widget shows status only.
- The app is built from source on each Mac. A ready-to-run download would need a paid Apple Developer account for notarization.

## Uninstall

```
bash Instalar.command --desinstalar
```

Settings and photos remain in `~/Library/Application Support/Capa`. Delete that folder if you do not want them.

## Credits

The printers' local protocol is documented by the community projects [ha-bambulab](https://github.com/greghesp/ha-bambulab) and [OpenBambuAPI](https://github.com/Doridian/OpenBambuAPI). `Sources/App/BambuCA.swift` contains Bambu Lab's public certificate authorities as distributed by ha-bambulab (MIT License).

Capa is not affiliated with or endorsed by Bambu Lab. "Bambu Lab" and the printer model names are trademarks of their owner.

## License

Copyright © 2026 Marco Ortiz.

Capa is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation, version 3. It is distributed in the hope that it will be useful, but without any warranty. See [LICENSE](LICENSE) for the full text.

Léelo en español: [LEEME.md](LEEME.md).
