# LoRa: Uplink over Meshtastic radio

Uplink can carry messages by LoRa radio through a Meshtastic board. This is a route like the relay, Direct, the local
network and SMS: it needs no internet and no phone signal, and it reaches a few kilometres from board to board, further
where other boards pass packets on. It is slow and the air is shared, so it carries small things only, when nothing
else reaches.

This page covers the board as it is set up (with the steps to do it again), why the firmware is Meshtastic, how the
route fits the app, what the first slice does, and what comes next.

## 1. The board

| | |
|---|---|
| Board | Heltec WiFi LoRa 32 **V3** (ESP32-S3 rev 0.2, 8 MB embedded flash, SX1262 radio, CP2102 USB bridge `10c4:ea60`) |
| How it was told apart | V2 is a plain ESP32 with an SX1276. V4 uses the S3's own USB (`303a:…`), not a CP2102. `esptool flash-id` said ESP32-S3 with 8 MB, so this is a V3 |
| Firmware before | Heltec's factory demo (`ESP32ChipID=…` on boot) |
| Firmware now | Meshtastic **2.7.26.54e0d8d** (stable), `heltec-v3` build |
| Node | `!43396bc4` (node number 1127836612), shown as "Meshtastic 6bc4" |
| LoRa | Region **US** (902–928 MHz, US915), preset LongFast, primary channel default |
| Network | Wi-Fi SSID Nocturnality. On 2026-12-01 it had DHCP address 192.168.18.117, with mDNS name `Meshtastic.local` and the client API on **TCP 4403** |
| Bluetooth | Off. Meshtastic on an ESP32 turns Bluetooth off while Wi-Fi is on |

### Steps to do it again

Plug the board in by USB. It shows up as `/dev/cu.usbserial-0001`, or `-XXXX` on another board.

1. Install the tools:
   ```bash
   pipx install esptool
   ```
   ```bash
   pipx install meshtastic
   ```
2. Check the chip (this only reads):
   ```bash
   ~/.local/bin/esptool --port /dev/cu.usbserial-0001 flash-id
   ```
3. Get the firmware. The zip is about 170 MB and holds every ESP32-S3 board:
   ```bash
   gh release download v2.7.26.54e0d8d -R meshtastic/firmware -p 'firmware-esp32s3-2.7.26.54e0d8d.zip'
   ```
   ```bash
   unzip firmware-esp32s3-2.7.26.54e0d8d.zip -d fw
   ```
   Check each file's md5 against `fw/firmware-heltec-v3-2.7.26.54e0d8d.mt.json`.
4. Erase and flash. This erases everything on the board. The offsets come from the partition table in the `.mt.json`
   file (app1 is at 0x340000 and spiffs at 0x670000):
   ```bash
   ~/.local/bin/esptool --port /dev/cu.usbserial-0001 erase-flash
   ```
   ```bash
   cd fw && ~/.local/bin/esptool --port /dev/cu.usbserial-0001 --baud 921600 write-flash 0x0 firmware-heltec-v3-2.7.26.54e0d8d.factory.bin 0x340000 mt-esp32s3-ota.bin 0x670000 littlefs-heltec-v3-2.7.26.54e0d8d.bin
   ```
5. Set the region. The radio does not transmit until a region is set:
   ```bash
   ~/.local/bin/meshtastic --port /dev/cu.usbserial-0001 --set lora.region US
   ```
6. Join Wi-Fi. Run this yourself, with your own network name and password:
   ```bash
   ~/.local/bin/meshtastic --port /dev/cu.usbserial-0001 --set network.wifi_enabled true --set network.wifi_ssid 'YOUR_SSID' --set network.wifi_psk 'YOUR_PASSWORD'
   ```
7. Check it is reachable. The board's boot log over USB names the address it got (`Obtained IP address: …`):
   ```bash
   ~/.local/bin/meshtastic --host Meshtastic.local --info
   ```

Worth doing next on the board:

- Give the board a reserved address in the router, so the app's `lora_host` setting doesn't go stale.
- Set aside a private channel for Uplink (see section 5).
- Set the owner name: `--set-owner 'Matt'`.

## 2. Why Meshtastic

- **It runs on this board as it comes.** `heltec-v3` is a tier-1 supported target.
- **It has a client API on every link a device has.** The same protobuf frames go over USB serial, over TCP on 4403
  (Wi-Fi), and over Bluetooth LE (a phone). The app can speak to a board on the desk, on the network, or in a pocket
  with one codec.
- **It is a mesh.** Packets flood across up to seven hops of other people's boards with no infrastructure. There are
  many Meshtastic boards already around, and they carry Uplink's packets without knowing what they are (PRIVATE_APP,
  port 256).
- **It has channel encryption and per-node keys (PKC).** That is a second layer under Uplink's own sealing.

Alternatives considered:

- **Raw LoRa firmware of our own.** Fewer bytes of overhead, but no mesh and no phone apps, and every board would need
  our firmware.
- **MeshCore.** Leaner routing, but a smaller ecosystem, and its companion protocol is less settled.
- **Reticulum/RNode.** A full network stack with its own identity layer that would overlap Uplink's.

Meshtastic's reach and API outweigh the extra bytes it adds to each packet.

## 3. How the route fits the app

Every route in Uplink implements `Carrier` (`lib/net/carrier.dart`). The `Switchboard` (`lib/net/switchboard.dart`)
chooses among routes, seals each `Envelope` with the pair's key, splits packets into parts with `Packet.split`, joins
them on the other side, tells copies apart, and answers. A route only carries bytes. The SMS route
(`lib/net/sms_carrier.dart`) is the closest model: a small route (133 bytes, up to six parts) that is not live.

`LoraCarrier` (`lib/net/lora/lora_carrier.dart`) is the same shape:

| Trait | Value | Why |
|---|---|---|
| `id` | `lora` | |
| `maxPacket` | 200 bytes | A mesh packet holds 233. This leaves headroom |
| `maxParts` | 6 | About 1 KB sealed, roughly 900 characters of text |
| `metered` | false | It costs nothing. It sits **last in the order** (a route not named in `Switchboard.order` comes after those that are), so the switchboard reaches it only when the relay, Direct, LAN and SMS don't reach |
| `live` | false | LongFast takes seconds per packet. Uplink's answer still comes back and completes the send, but the switchboard doesn't hold the next route waiting on it |

Because `maxPacket` is at or below `Switchboard.smallRoute`, packets on this route are **sealed the old way, without
the forward-secrecy prekey**, as on SMS. That keeps a text to one or two packets.

**End to end.** What reaches the board is already an Uplink `Packet`: one byte of version and flags, the sender's
16-byte name, then the envelope sealed with the pair's key. The board adds its channel's AES on top. Every board on
the channel hears every packet. Only the one it was sealed for can open it. Any other install fails `NetCrypto.open`
and drops it silently: no answer, no fsk ask. The test "a text crosses the mesh…" checks this with a third install on
the same mesh.

**Addressing.** A packet's header carries the sender's Uplink name in the clear, so the carrier keeps a map from each
Uplink name to the board it was last heard from. A packet to someone not yet heard from goes to every board
(`to = 0xFFFFFFFF`, no mesh ack). Once they have been heard from, packets go to their board alone, with `want_ack`,
and Meshtastic retries across the mesh itself. The map is only a routing guess. Nothing is trusted because of it,
since everything is still opened with the pair's key.

**The wire.** `lib/net/lora/meshtastic_wire.dart` is a hand-written subset of Meshtastic's protobufs (ToRadio
packet / want_config / heartbeat; FromRadio packet / my_info / config_complete_id / rebooted / queueStatus; Data;
Routing.error_reason), so the app takes on no protobuf package. The field numbers were checked against the
Meshtastic Python client's generated code. `MeshFramer` cuts `0x94 0xC3 len_hi len_lo` frames out of the stream and
skips the log text the board writes between them.

**Links.** `MeshLink` is the byte stream to the board. `TcpMeshLink` (`mesh_link_io.dart`) is the first one: TCP to
port 4403, with a heartbeat every five minutes. In a browser there is none (`mesh_link_web.dart`). The carrier asks
the board for its config (`want_config_id`), comes up when the matching `config_complete_id` arrives, goes down with a
reason if the board can't be reached or doesn't answer within 20 seconds, and tries again every 15 seconds.

## 4. The first slice: what works now

- The route, the wire, the TCP link, and the wiring in `Net.start` (`lib/net/net.dart`). Where the kept choice
  `lora_host` (`LoraCarrier.hostChoice`) names a board (`192.168.18.117` or `Meshtastic.local:4403`), the LoRa route
  is added after the relay and SMS. Settings › Routes lists it with its on/off switch, as it does every route.
- `test/lora_test.dart` (11 tests):
  - frames found among log text and across chunks;
  - packets encoded and read back;
  - the route coming up, and going down with a reason;
  - a text crossing a stand-in mesh of three boards to the one it was sealed for, answered, with the words nowhere on
    the air;
  - the first packet broadcast and the next one sent to that board alone, with the mesh's ack;
  - a long text (about 280 characters) crossing in pieces and joined again;
  - a text too long even in pieces not sent this way.
- **Checked on the real board** over Wi-Fi from the Dart code: the carrier came up, read node `!43396bc4`, and the
  board accepted a sealed Uplink packet for transmit (QueueStatus `res=0`).
  - A text reaching *another* person needs a second board. With one board, nothing can be heard back.

## 5. Next

1. **Settings field for the board.** Settings › Routes › LoRa needs a field for `lora_host`, ideally finding boards
   by mDNS (`_meshtastic._tcp`). Until then the route exists only where the choice is set.
2. **A second board, and a real two-way test**, for example one on a Mac and one on a phone.
3. **USB serial link.** The same frames at 115200 baud, through a serial package on macOS, Windows and Linux. This
   also lets the board run with Wi-Fi off and Bluetooth on.
4. **Bluetooth LE link for phones.** Meshtastic's GATT service (`6ba1b218-15a8-461f-9fa8-5dcae273eafd`; toRadio,
   fromRadio and fromNum characteristics) carries the same protobufs without the 4-byte frame header. Android and iOS
   then reach a board in a pocket.
5. **A private channel for Uplink.** On the default LongFast channel, anyone can see an Uplink packet's sender name
   (16 bytes) and size, though not its words. A secondary channel with its own PSK, given to friends with the friend
   invite, hides those from strangers' boards. The carrier already takes a `channel`.
6. **Pacing.** US LongFast moves roughly 1 kbit/s, shared. Queue sends by the board's `QueueStatus.free`, and let
   only what is allowed on a metered route (texts, a first greeting, a call's ring) go by LoRa. A new trait on
   `CarrierTraits`, "scarce", would let the switchboard keep typing indicators and receipts off this route.
7. **Telling a person's board.** Exchange each install's node number in the friend card, so the first packet goes to
   one board, not to every board.
