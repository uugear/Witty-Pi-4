# Witty-Pi-4

Witty Pi is an add-on board that adds realtime clock and power management to your Raspberry Pi. It can define your Raspberry Pi’s ON/OFF sequence, and significantly reduce the energy usage. Witty Pi 4 is the fourth generation of Witty Pi and it has these hardware resources onboard:

*   Factory calibrated and temperature compensated realtime clock with ±2ppm accuracy.
*   Dedicated temperature sensor with 0.125 °C resolution.
*   On-board DC/DC converter that accepts up to 30V DC.
*   AVR 8-bit microcontroller (MCU) with 8 KB programmable flash.

![](https://user-images.githubusercontent.com/6317566/174240816-01f8ac49-55d1-486a-bfef-b6471371125b.png)

Witty Pi 4 supports all Raspberry Pi models with 40-pin header, including A+, B+, 2B, Zero, Zero W, Zero 2 W, 3B, 3B+, 4B and 5B.

### **References:**

*   [Witty Pi 4 Product Page](https://www.uugear.com/product/witty-pi-4/)
*   [Witty Pi 4 User Manual](https://www.uugear.com/doc/WittyPi4_UserManual.pdf)


### Modify the Firmware

If you want to change the behavior of Witty Pi 4, you can modify the firmware, compile it and upload it to your Witty Pi 4 board.

Pre-compiled firmware for all boards is available on the [Releases](https://github.com/uugear/Witty-Pi-4/releases) page.

| Board | Firmware ID | Source | Product selection |
|---|---|---|---|
| Witty Pi 4 | 0x26 | `Firmware/WittyPi4` | `WP4_PRODUCT` = 1 |
| Witty Pi 4 Mini | 0x36 | `Firmware/WittyPi4` | `WP4_PRODUCT` = 2 |
| Witty Pi 4 L3V7 | 0x37 | `Firmware/WittyPi4_L3V7` | (not needed) |

Witty Pi 4 and Witty Pi 4 Mini share the same source code; the firmware ID is selected at compile time with `WP4_PRODUCT`. The firmware revision is defined by `FIRMWARE_REVISION` in each sketch.

#### Compile in Arduino IDE

1. Install [ATTinyCore (V1.5.2)](https://github.com/SpenceKonde/ATTinyCore) in your Arduino IDE.
2. Use these settings in Arduino IDE:

   ![](https://github.com/uugear/Witty-Pi-4/raw/main/Firmware/WittyPi4_Arduino_Settings.png)

3. Open the sketch for your board:
   - Witty Pi 4 or Witty Pi 4 Mini: open `Firmware/WittyPi4/WittyPi4.ino` and uncomment **one** of the `#define WP4_PRODUCT` lines near the top of the file. Compilation stops with an error if no product is selected.
   - Witty Pi 4 L3V7: open `Firmware/WittyPi4_L3V7/WittyPi4_L3V7.ino`.
4. Compile the firmware from menu Sketch -> Verify/Compile.

#### Compile with build.sh (macOS / Linux)

`Firmware/build.sh` builds the firmware for all three boards in one run. It requires Arduino IDE 1.8.x (for `arduino-builder`), ATTinyCore 1.5.2 and python3.

    cd Firmware
    ./build.sh

The output files are written to `Firmware/build/`:

- `WittyPi4_RevN.hex`
- `WittyPi4_Mini_RevN.hex`
- `WittyPi4_L3V7_RevN.hex`

where `N` is the `FIRMWARE_REVISION` value in the source code. The script also verifies that the Witty Pi 4 and Witty Pi 4 Mini images differ only in the firmware ID, and prints the SHA-256 checksums of the output files.

If Arduino IDE or its data folder is not at the default location, set `ARDUINO_IDE` and/or `ARDUINO_DATA`, for example:

    ARDUINO_IDE=/opt/arduino-1.8.19 ARDUINO_DATA=~/.arduino15 ./build.sh

Do not uncomment the `#define WP4_PRODUCT` lines when using `build.sh`: the script defines the product itself, and its check will fail if the definition in the source code overrides it.

#### Upload the Firmware

To upload the firmware to Witty Pi, you can follow [this document](https://www.uugear.com/portfolio/compile-flash-firmware-for-witty-pi-4/).
