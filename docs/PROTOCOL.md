# Display protocol: USB 1A2C:4D84

Worked out by disassembling the vendor's COOLLEO-DIG 1.0.1.7 for interoperability; no vendor code is included here. The layout matches [coolleo-display-linux](https://github.com/NGK-999/coolleo-display-linux), written independently of this project.

## Device

USB composite device using standard HID drivers. The display channel is the collection with usage page `0xFF01`, usage `0x01`, feature report length 64.

Vendor ID `1A2C` is common on keyboards, so match both USB IDs and the descriptor. The Windows monitor checks the device's reported VID and PID before validating the HID collection.

## Report

Sent as a HID **feature report**, about once a second.

| Byte | Meaning |
|---|---|
| 0 | `0x07` report ID |
| 1-3 | temperature: hundreds, tens, ones (values `0x00`-`0x09`, not ASCII) |
| 4 | high nibble: bar 0-10 = min(°C / 10, 10); low nibble: 0 = °C, 1 = °F |
| 5-7 | power in watts: hundreds, tens, ones |
| 8-63 | `0x00` |

No checksum, sequence number, initialization or shutdown command. The display turns off when reports stop; the delay has not been measured.

## Verified on hardware

`07 01 02 03 40 00 05 06` followed by zeros showed temperature 123, power 56 and 4 bar segments, sent from a normal (non-administrator) process.

Not verified: the °F flag, other bar levels, the timeout length.

## Other models

`1A2C:4C84` appears to use the same report (untested). `1A2C:4E87` uses a different protocol; do not send this report to it.
