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
