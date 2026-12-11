# MAC address discovery investigation

Wake-on-LAN requires the MAC address of the target's wake-capable network
adapter. Network discovery can find IP addresses and names without necessarily
being able to find those MAC addresses.

## Android 17 test

The experimental discovery build was tested on Android 17 on one network.
It did not discover any MAC addresses. This does not establish that the same
methods fail on every device or network.

All five test devices were discovered by IP address:

- A Windows 11 computer
- An Android 17 smartphone
- A Debian 13 Linux server
- A FRITZ! router
- A smart hub

| Method | What was tried | Limitations |
| --- | --- | --- |
| ARP cache | Read `/proc/net/arp` after scanning. | Access was denied. [Android 10 and newer restrict access to `/proc/net`](https://developer.android.com/about/versions/10/privacy/changes#proc-net-filesystem). |
| Netlink neighbor table | Query IPv4 neighbors through an experimental native netlink request. | Android access varies by version and device; cached entries may be missing, stale, or represent a proxy. |
| NetBIOS node status | Request the unit ID from discovered hosts. | Only hosts that support and respond to NetBIOS may provide a usable identifier. |
| mDNS service records | Look for AirPlay `deviceid` and RAOP service identifiers, and resolve their IPv4 addresses. | Only devices advertising these services can provide candidates; the identifier is not guaranteed to be the wake-capable adapter. |
| SNMP | Query each discovered host using read-only SNMP v2c with the `public` community, mapping the IP to an interface and its physical address. | Requires an accessible SNMP agent with that community and appropriate information. |

These approaches were experiments, not reliable general-purpose discovery.
Based on these results, automatic MAC discovery was not included in the app.
MAC candidates can belong to a different adapter or be stale; verify the MAC
against the device's wake-capable adapter. Sleeping devices may not be found
by an active scan, so their MAC must be recorded while awake or entered
manually.

## Device-name diagnostics experiment

The app already resolves names using reverse DNS, NetBIOS, unicast mDNS PTR,
LLMNR PTR, and Windows RPC when TCP port 135 is detected. It displays the first
usable name; a later response does not replace it.

In the experimental Android debug build, open Discover, wait for the scan to
finish, and tap the bug icon. Run the diagnostics once with the multicast lock
off and once with it on, copying each report. Reports contain private local IP
addresses and device names: review them before sharing.

The report runs the existing name methods independently on devices found by the
normal scan, so their results can be compared even when a name is already
known. NetBIOS and unicast PTR are limited to the phone's local /24. It also
tries multicast mDNS for a fixed list of common services and SSDP/UPnP for
friendly names, manufacturers, and models. SSDP descriptions are fetched only
from the responding IPv4 device on that /24. A device may answer none of these
queries; service instance names are not necessarily hostnames.

The multicast lock requires the debug build's
`CHANGE_WIFI_MULTICAST_STATE` permission but no location prompt. It can affect
multicast reception, not ARP access. This experiment does not request location
or Nearby devices permissions and does not infer a wake-capable MAC from a
Wi-Fi BSSID or vendor name.
