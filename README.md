<img src="docs/icon.png" width="96" align="right"  alt=""/>

# SimpleWoL - Simple Wake on Lan

<!-- <a href="https://github.com/herzhenr/simple-wake-on-lan/actions/workflows/release-android.yml/badge.svg?branch=main"><img src="https://github.com/herzhenr/simple-wake-on-lan/actions/workflows/release-android.yml"></a>
  <a href="https://github.com/herzhenr/simple-wake-on-lan/actions/workflows/release-ios.yml/badge.svg?branch=main"><img src="https://github.com/herzhenr/simple-wake-on-lan/actions/workflows/release-ios.yml"></a> -->

<p float="center">
  <a href="https://opensource.org/licenses/MIT"><img src="https://img.shields.io/badge/License-MIT-green.svg" alt="MIT License"></a>
  <a href="https://flutter.dev"><img src="https://img.shields.io/badge/Flutter-%2302569B.svg?logo=Flutter&logoColor=white" alt="Flutter"></a>
  <a href="https://www.dart.dev"><img src="https://img.shields.io/badge/Dart-%230175C2.svg?logo=dart&logoColor=white" alt="Dart"></a>
  <a href="https://play.google.com/store/apps/details?id=com.henrikherzig.simplewol"><img src="https://img.shields.io/badge/Google_Play-414141?logo=google-play&logoColor=white" alt="Google Play"></a>
  <a href="https://apps.apple.com/de/app/simple-wake-on-lan/id6449835474"><img src="https://img.shields.io/badge/App_Store-0D96F6?logo=app-store&logoColor=white" alt="App Store"></a>
  <a href="https://github.com/herzhenr/simple-wake-on-lan/actions/workflows/lint.yml"><img src="https://github.com/herzhenr/simple-wake-on-lan/actions/workflows/lint.yml/badge.svg?branch=main" alt="Workflow Lint"></a>
  <a href="https://github.com/herzhenr/simple-wake-on-lan/releases"><img src="https://img.shields.io/github/release/herzhenr/simple-wake-on-lan.svg?logo=github&color=blue" alt="GitHub Release"></a>
</p>

Simple Wake on Lan is a simple cross-platform Flutter application for Android,
iOS, and Linux desktop to send Wake On Lan packets to a device.

<p align="center">
<a href="https://play.google.com/store/apps/details?id=com.henrikherzig.simplewol"><img src="docs/googlePlay.png" style="height: 60px;" alt="Get it on Google Play"></a>
&nbsp &nbsp
<a href="https://apps.apple.com/de/app/simple-wake-on-lan/id6449835474"><img src="docs/appStore.svg" style="height: 60px;" alt="Download on the App Store"></a>
</p>

## Usage
Wake on LAN (WoL) is a network protocol that allows a device to be turned on or awakened remotely
over a network while it is sleeping. This project aims to make the process of waking devices easy with a mobile application. 

<!--- by including features like automatic device discovery so the user does not have to enter details of a device they want to wake up manually, a simple interface to send the Wake On Lan packets and the possibility to export and import the user data as a `json` file. -->

## Screenshots


|                                          |                                     |
|:----------------------------------------:|:-----------------------------------:|
| ![play_integrity](docs/screenshot-1.png) | ![dark_mode](docs/screenshot-2.png) |  

|                                    |                                 |
|:----------------------------------:|:-------------------------------:|
| ![settings](docs/screenshot-3.png) | ![about](docs/screenshot-4.png) |

## Features

- Automatic device discovery
- Simple interface to send Wake On Lan packets
- Export and import user data as a `json` file (see below)

Discovery scans the Wi-Fi IPv4 /24 subnet using TCP connections to ports 445,
135, 3389, 5357, 80 and 22. An accepted or refused connection counts as a
response. On Android and iOS, the optional Thorough discovery setting also
checks hosts that do not respond to TCP with ICMP. It is off by default and
may make discovery take longer. Android requires the system ping command.
Discovery does not scan beyond that /24 even on larger subnets. Device names
are looked up as devices are discovered and appear when available; names and
MAC addresses may still need to be entered manually. Firewalls and silent
devices can affect discovery and status checks; a lack of response does not
prove a device is offline. Home status checks try TCP first, then ICMP on
Android and iOS if TCP is inconclusive. Status is unknown while refreshing or
if a check fails; a completed check with no response is shown as offline, but
does not prove the device is offline. Returning to the app or home screen
refreshes the displayed status.

Wake destinations may be IPv4 addresses or hostnames resolving to IPv4. The
app sends direct packets and, for targets on the local Wi-Fi subnet, also sends
to its calculated directed broadcast address. If the subnet is unavailable or
the target is outside it, only direct packets are sent and the app reports this.

[MAC address discovery investigation](docs/mac-discovery.md)

The app stores the added devices in a `json` file which can be exported and
imported within the app UI. The default device type is Generic; existing and
imported `other` types, as well as missing or unrecognized types, use Generic.
Recognized types such as `desktop` are preserved. An example of the file
structure is shown below:
```json
[
  {
    "id": "6b353440-d183-11ed-964b-69a9facd6cfd",
    "hostName": "Raspberry Pi",
    "ipAddress": "192.168.1.9",
    "macAddress": "12:12:12:12:12:12",
    "wolPort": 9,
    "deviceType": "desktop",
    "modified": "2023-04-14T14:17:45.974511"
  },
  {
    "id": "87c87ab0-d184-13ed-9d56-a5f550305985",
    "hostName": "Printer",
    "ipAddress": "192.168.1.10",
    "macAddress": "f0:f0:f0:f0:f0:f0",
    "wolPort": 9,
    "deviceType": "printer",
    "modified": "2023-04-14T14:18:14.997081"
  }
]
```

## Download

- You can download the latest version of the app from [GitHub Releases]()
- Download from the [PlayStore](https://play.google.com/store/apps/details?)
- Download from the [App Store](https://apps.apple.com/de/app/)

## Architecture
The app is built using the [Flutter](https://flutter.dev/) framework. It uses the [Material 3](https://m3.material.io) design system from Google.

## Build
To build the app yourself, you need to have the Flutter SDK installed. You can find the installation instructions [here](https://flutter.dev/docs/get-started/install).

### Fedora Linux

Install the Flutter Linux desktop build dependencies, then run the app:

```sh
sudo dnf install clang cmake ninja-build pkgconf-pkg-config gtk3-devel
flutter config --enable-linux-desktop
flutter pub get
flutter run -d linux
```

To create a release build, run `flutter build linux --release`. The bundle is
created under `build/linux/x64/release/bundle`. JSON exports use the native
save-file dialog on Linux.

## Modernization
See the [decision log](docs/modernization-log.md) for fork research, changes,
open questions, and release-readiness limitations.

## License
This project is licensed under the MIT License - see the [LICENSE](LICENSE) file for details

```License
Copyright (c) 2023 Henrik Herzig

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```