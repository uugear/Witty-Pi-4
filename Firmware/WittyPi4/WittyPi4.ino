/**
 * Firmware for Witty Pi 4, Witty Pi 4 Mini and Witty Pi 4 L3V7
 *
 * Revision: see FIRMWARE_REVISION
 */

// When compiling in Arduino IDE, uncomment ONE of these lines (build.sh sets it automatically):
// #define WP4_PRODUCT 1   // Witty Pi 4
// #define WP4_PRODUCT 2   // Witty Pi 4 Mini
// #define WP4_PRODUCT 3   // Witty Pi 4 L3V7
#include "product.h"
#define FIRMWARE_REVISION  8

#define SDA_PIN 2
#define SDA_PORT PORTB
#define SCL_PIN 0
#define SCL_PORT PORTA
#include "SoftWireMaster.h"

#include "watchdog.h"

#include <WireS.h>
#include <core_timers.h>
#include <avr/sleep.h>
#include <util/atomic.h>
#include <EEPROM.h>

/*
 * Pin assignment (Arduino pin numbers follow ATTinyCore's "old" pin mapping)
 *
 *   Arduino pin  Port pin  Function
 *   0            PB0       listen to SYS_UP / drive white LED
 *   1            PB1       button
 *   2            PB2       SDA for internal I2C (ATtiny841 as master, see SDA_PIN)
 *   3            PA7       CTRL, controls the 5V output
 *   4            PA6       SDA for I2C (ATtiny841 as slave)
 *   5            PA5       listen to Raspberry Pi's TXD
 *   6            PA4       SCL for I2C (ATtiny841 as slave)
 *   7 (A3)       PA3       ADC3, VK
 *   8 (A2)       PA2       ADC2, VOUT
 *   9 (A1)       PA1       ADC1, VIN
 *   10           PA0       SCL for internal I2C (ATtiny841 as master, see SCL_PIN)
 *
 * Digital pins are accessed directly with the PINx/DDRx/PORTx/PUEx registers,
 * instead of pinMode()/digitalWrite()/digitalRead(), to save flash memory.
 * On ATtiny841 the pull-up resistors are enabled with PUEA/PUEB, not with PORTx.
 */
#define BIT_SYS_UP                0   // PB0: listen to SYS_UP
#define BIT_LED                   0   // PB0: drive white LED
#define BIT_BUTTON                1   // PB1: button
#define BIT_CTRL                  7   // PA7: control output
#define BIT_TX_UP                 5   // PA5: listen to Raspberry Pi's TXD
#define BIT_SDA                   6   // PA6: SDA for I2C (ATtiny841 as slave)
#define BIT_SCL                   4   // PA4: SCL for I2C (ATtiny841 as slave)

#define PIN_VIN                   A1  // pin to ADC1
#define PIN_VOUT                  A2  // pin to ADC2
#define PIN_VK                    A3  // pin to ADC3

/*
 * Voltages and current are calculated with integers only, so the floating-point library is not needed.
 *
 * The ADC uses the internal 1.1V reference. VIN and VOUT are measured through 1/57 voltage dividers,
 * VK is measured directly:
 *   1 LSB at VIN or VOUT = 57 * 1.1V / 1023 = 190/31 x 10mV
 *   1 LSB at VK          = 1.1V / 1023
 * Values are calculated in 10mV (or 10mA) and rounded down. The calibration registers (I2C_CONF_ADJ_xxx)
 * are signed values in the same unit.
 *
 * Input voltages are compared as "voltage codes":
 *   code = 2 * floor(V / 10mV), plus 1 if V is not a multiple of 10mV
 * Comparing a code with VCODE(n) gives exactly the same result as comparing V with n x 10mV,
 * for any of <, <=, > and >=.
 */
#define VCODE(cv) (2 * (int)(cv))

#define ADDRESS_LM75B           0x48  // LM75B address in internal I2C bus
#define ADDRESS_RTC             0x51  // PCF85063 address in internal I2C bus

#define TEMPERATURE_UNKNOWN     (-128)  // LM75B can not be read (the temperatures it measures are -55~125)

/*
 * I2C registers
 * 
 * Registers with index 0~15 are readonly
 * Registers with index 16~49 can be read/wrote
 * Registers with index >= 50 are vitual registers
 */

/*
 * read-only registers
 */
#define I2C_ID                      0   // firmware id, see FIRMWARE_ID in product.h
#define I2C_VOLTAGE_IN_I            1   // integer part for input voltage
#define I2C_VOLTAGE_IN_D            2   // decimal part (x100) for input voltage
#define I2C_VOLTAGE_OUT_I           3   // integer part for output voltage
#define I2C_VOLTAGE_OUT_D           4   // decimal part (x100) for output voltage
#define I2C_CURRENT_OUT_I           5   // integer part for output current
#define I2C_CURRENT_OUT_D           6   // decimal part (x100) for output current
#define I2C_POWER_MODE              7   // Witty Pi 4 / Mini: 1 if Witty Pi is powered via the DC input, 0 if direclty use 5V input
                                        // Witty Pi 4 L3V7: 0 if Witty Pi is powered with USB-C 5V, 2 if Witty Pi is powered with 3.7V battery
#define I2C_LV_SHUTDOWN             8   // 1 if system was shutdown by low voltage, otherwise 0
#define I2C_ALARM1_TRIGGERED        9   // 1 if alarm1 (startup) has been triggered
#define I2C_ALARM2_TRIGGERED        10  // 1 if alarm2 (shutdown) has been triggered
#define I2C_ACTION_REASON           11  // the latest action reason: 1-alarm1; 2-alarm2; 3-click; 4-low voltage; 5-voltage restored; 6-over temperature; 7-below temperature; 8-alarm1 delayed; 9-USB 5V connected (L3V7 only); 10-power connected; 11-reboot; 12-guaranteed wake
#define I2C_FW_REVISION             12  // the firmware revision
#define I2C_RESET_FLAGS             13  // MCUSR at the latest MCU start-up: bit0-power-on; bit1-external reset; bit2-brown-out; bit3-watchdog; bit7~4-SITE_xxx code when bit3 is set
#define I2C_POWER_CUT_REASON        14  // reason for the latest power cut: 1-MCU start-up; 2-shutdown completed; 3-forced by long press
#define I2C_START_COUNT             15  // number of MCU start-ups (any reset), saved to EEPROM, wraps around after 254

/*
 * readable/writable registers
 */
#define I2C_CONF_ADDRESS            16  // I2C slave address: defaul=0x08
#define I2C_CONF_DEFAULT_ON         17  // turn on RPi when power is connected: 1=yes, 0=no
#define I2C_CONF_PULSE_INTERVAL     18  // pulse interval (in seconds, for LED and dummy load): default=4 (4 sec)
#define I2C_CONF_LOW_VOLTAGE        19  // low voltage threshold (x10), 255=disabled
#define I2C_CONF_BLINK_LED          20  // how long the white LED should stay on (in ms), 0 if white LED should not blink.
#define I2C_CONF_POWER_CUT_DELAY    21  // the delay (x10) before power cut: default=70 (7 sec)
#define I2C_CONF_RECOVERY_VOLTAGE   22  // Witty Pi 4 / Mini: voltage (x10) that triggers recovery, 255=disabled
                                        // Witty Pi 4 L3V7: set to non-zero value to wake up RPi when USB 5V is connected, default=255
#define I2C_CONF_DUMMY_LOAD         23  // how long the dummy load should be applied (in ms), 0 if dummy load is off.
#define I2C_CONF_ADJ_VIN            24  // adjustment for measured Vin (x100), range from -127 to 127
#define I2C_CONF_ADJ_VOUT           25  // adjustment for measured Vout (x100), range from -127 to 127
#define I2C_CONF_ADJ_IOUT           26  // adjustment for measured Iout (x100), range from -127 to 127

#define I2C_CONF_SECOND_ALARM1      27  // Second_alarm register for startup alarm (BCD format)
#define I2C_CONF_MINUTE_ALARM1      28  // Minute_alarm register for startup alarm (BCD format)
#define I2C_CONF_HOUR_ALARM1        29  // Hour_alarm register for startup alarm (BCD format)
#define I2C_CONF_DAY_ALARM1         30  // Day_alarm register for startup alarm (BCD format)
#define I2C_CONF_WEEKDAY_ALARM1     31  // Weekday_alarm register for startup alarm (BCD format)

#define I2C_CONF_SECOND_ALARM2      32  // Second_alarm register for shutdown alarm (BCD format)
#define I2C_CONF_MINUTE_ALARM2      33  // Minute_alarm register for shutdown alarm (BCD format)
#define I2C_CONF_HOUR_ALARM2        34  // Hour_alarm register for shutdown alarm (BCD format)
#define I2C_CONF_DAY_ALARM2         35  // Day_alarm register for shutdown alarm (BCD format)
#define I2C_CONF_WEEKDAY_ALARM2     36  // Weekday_alarm register for shutdown alarm (BCD format)

#define I2C_CONF_RTC_OFFSET         37  // standard value for RTC offset register
#define I2C_CONF_RTC_ENABLE_TC      38  // set to 1 to enable temperature compensation
#define I2C_CONF_FLAG_ALARM1        39  // a flag that indicates alarm1 is triggered and not processed
#define I2C_CONF_FLAG_ALARM2        40  // a flag that indicates alarm2 is triggered and not processed

#define I2C_CONF_IGNORE_POWER_MODE  41  // set 1 to ignore I2C_POWER_MODE for low voltage shutdown and recovery (not on Witty Pi 4)
#define I2C_CONF_IGNORE_LV_SHUTDOWN 42  // set 1 to ignore I2C_LV_SHUTDOWN for low voltage shutdown and recovery

// Witty Pi 4 always ignores I2C_CONF_IGNORE_POWER_MODE: its USB-C 5V is tied to the output of the DC/DC converter and
// back-feeds VIN to about 4.6V, so in power mode 0 the measured input voltage does not belong to a supply on VIN.
// Witty Pi 4 Mini only monitors VIN and L3V7 has separate USB and battery inputs, so they honor the register.
#define POWER_MODE_IGNORED  (WP4_PRODUCT != PRODUCT_WITTY_PI_4 && i2cReg[I2C_CONF_IGNORE_POWER_MODE] == 1)

#define I2C_CONF_BELOW_TEMP_ACTION  43  // action for below temperature: 0-do nothing; 1-shutdown; 2-startup
#define I2C_CONF_BELOW_TEMP_POINT   44  // set point for below temperature
#define I2C_CONF_OVER_TEMP_ACTION   45  // action for over temperature: 0-do nothing; 1-shutdown; 2-startup
#define I2C_CONF_OVER_TEMP_POINT    46  // set point for over temperature

#define I2C_CONF_DEFAULT_ON_DELAY   47  // the delay (in second) between MCU initialization and turning on Raspberry Pi, when I2C_CONF_DEFAULT_ON = 1
#define I2C_CONF_MISC               48  // 8 bits for miscellaneous configuration. 
                                        //   bit-0: set to 1 to disable alarm1 (startup) delay
#define I2C_CONF_GUARANTEED_WAKE    49  // 8 bits for guarenteed wake configuration.
                                        //   bit-0~6: guaranteed wake duration (0~127)
                                        //   bit-7: guaranteed wake duration unit (0=hour, 1=day)

#define I2C_REG_COUNT               50  // number of (non-virtual) I2C registers

/*
 * virtual registers (mapped to LM75B or RCF85063)
 */
#define I2C_LM75B_TEMPERATURE       50  // mapped to temperature register in LM75B (2 bytes, readonly)
#define I2C_LM75B_CONF              51  // mapped to configuration register in LM75B
#define I2C_LM75B_THYST             52  // mapped to hysteresis temperature register in LM75B (2 bytes)
#define I2C_LM75B_TOS               53  // mapped to overtemperature register in LM75B (2 bytes)

#define I2C_RTC_CTRL1               54  // mapped to Control_1 register in PCF85063
#define I2C_RTC_CTRL2               55  // mapped to Control_2 register in PCF85063
#define I2C_RTC_OFFSET              56  // mapped to Offset register in PCF85063
#define I2C_RTC_RAM_BYTE            57  // mapped to RAM_byte register in PCF85063
#define I2C_RTC_SECONDS             58  // mapped to Seconds register in PCF85063
#define I2C_RTC_MINUTES             59  // mapped to Minutes register in PCF85063
#define I2C_RTC_HOURS               60  // mapped to Hours register in PCF85063
#define I2C_RTC_DAYS                61  // mapped to Days register in PCF85063
#define I2C_RTC_WEEKDAYS            62  // mapped to Weekdays register in PCF85063
#define I2C_RTC_MONTHS              63  // mapped to Months register in PCF85063
#define I2C_RTC_YEARS               64  // mapped to Years register in PCF85063
#define I2C_RTC_SECOND_ALARM        65  // mapped to Second_alarm register in PCF85063
#define I2C_RTC_MINUTE_ALARM        66  // mapped to Minute_alarm register in PCF85063
#define I2C_RTC_HOUR_ALARM          67  // mapped to Hour_alarm register in PCF85063
#define I2C_RTC_DAY_ALARM           68  // mapped to Day_alarm register in PCF85063
#define I2C_RTC_WEEKDAY_ALARM       69  // mapped to Weekday_alarm register in PCF85063
#define I2C_RTC_TIMER_VALUE         70  // mapped to Timer_value register in PCF85063
#define I2C_RTC_TIMER_MODE          71  // mapped to Timer_mode register in PCF85063

/**
 * Reason for latest action (used by I2C_ACTION_REASON register)
 */
#define REASON_ALARM1             1
#define REASON_ALARM2             2
#define REASON_CLICK              3
#define REASON_LOW_VOLTAGE        4
#define REASON_VOLTAGE_RESTORE    5
#define REASON_OVER_TEMPERATURE   6
#define REASON_BELOW_TEMPERATURE  7
#define REASON_ALARM1_DELAYED     8
#define REASON_USB_5V_CONNECTED   9   // Witty Pi 4 L3V7 only
#define REASON_POWER_CONNECTED    10
#define REASON_REBOOT             11
#define REASON_GUARANTEED_WAKE    12

/**
 * Reason for latest power cut (used by I2C_POWER_CUT_REASON register, not saved to EEPROM)
 */
#define CUT_REASON_STARTUP        1   // power is cut when MCU starts (after any reset)
#define CUT_REASON_SHUTDOWN       2   // power is cut after the shutdown process completed
#define CUT_REASON_FORCED         3   // power is cut because button is pressed and held

/**
 * Code section that is running (bit7~4 of I2C_RESET_FLAGS after a watchdog reset)
 * Each interrupt routine sets its code when it starts and restores the previous code when it returns.
 */
#define SITE_NONE                 0   // main program, no interrupt routine is running
#define SITE_WDT_LED              1   // watchdog interrupt: white LED
#define SITE_WDT_POWER_MODE       2   // watchdog interrupt: power mode (Witty Pi 4 L3V7)
#define SITE_WDT_LOW_VOLTAGE      3   // watchdog interrupt: low voltage detection
#define SITE_WDT_TEMPERATURE      4   // watchdog interrupt: temperature actions (reads LM75B)
#define SITE_WDT_ALARM            5   // watchdog interrupt: RTC alarms (reads RTC)
#define SITE_WDT_ADJUST_RTC       6   // watchdog interrupt: RTC offset adjustment (writes RTC)
#define SITE_WDT_DELAYED_ALARM1   7   // watchdog interrupt: delayed startup alarm
#define SITE_I2C_REQUEST          8   // I2C slave: master reads from this device
#define SITE_I2C_RECEIVE          9   // I2C slave: master writes to this device
#define SITE_TXD                  10  // pin change interrupt for TXD
#define SITE_BUTTON_SYS_UP        11  // pin change interrupt for button and SYS_UP
#define SITE_TIMER1               12  // Timer1 interrupt (power cut delay), including sleep() after power cut

/**
 * Watchdog: interrupt and system reset mode, 1 second (WDP = 0110)
 * The interrupt is the time base of this firmware. The hardware clears WDIE at each time-out, and the
 * interrupt routine sets it again when it completes; if it does not, the next time-out resets the MCU.
 */
#define WATCHDOG_CONFIG           (_BV(WDIE) | _BV(WDE) | _BV(WDP2) | _BV(WDP1))

/**
 * Delay (in seconds) before the low-voltage flag set while the power is off is saved to EEPROM.
 * When the power source is removed, the input voltage passes the threshold while it falls, and the MCU
 * resets before the delay ends, so the flag is not saved and is not reported after the next power-on.
 */
#define LV_FLAG_SAVE_DELAY        60


volatile byte i2cReg[I2C_REG_COUNT];

volatile char i2cIndex = 0;

volatile boolean buttonPressed = false;

volatile boolean powerIsOn = false;

volatile boolean listenToTxd = false;

volatile boolean systemIsUp = false;

volatile boolean turningOff = false;

volatile boolean wakeupByWatchdog = false;

volatile boolean watchdogTicked = false;  // set by every watchdog interrupt, cleared by the sleep loop

volatile boolean i2cActive = false;       // an I2C transaction with this device is in progress
volatile byte i2cActiveTicks = 0;         // watchdog interrupts since the transaction started

volatile boolean ledIsOn = false;

volatile unsigned int powerCutDelay = 0;

volatile boolean isButtonClickEmulated = false;

volatile byte skipAdjustRtcCount = 0;

volatile byte skipTempShutdownCount = 0;

volatile byte skipPulseCount = 0;

volatile byte skipLowVoltageDetectCount = 0;

volatile byte alarm1Delayed = 0;

volatile byte ledUpTime = 0;

volatile byte lastButton = 1;

volatile byte lastSystemUp = 0;

volatile boolean turnOffFromTXD = false;

volatile unsigned long guaranteedWakeCounter = 0;

volatile byte lowVoltageCacheInteger = 0;

volatile byte lowVoltageCacheDecimal = 0;

volatile byte lvFlagSaveCountdown = 0;

SoftWireMaster softWireMaster;  // software I2C master


void setup() {
  // initialize software I2C master
  softWireMaster.begin();

  // initialize pin states and make sure power is cut
  // (SYS_UP, TX_UP, VIN, VOUT and VK stay as after reset: input without pull-up)
  PORTB |= _BV(BIT_BUTTON);                 // button: input with pull-up
  PUEB |= _BV(BIT_BUTTON);
  DDRA |= _BV(BIT_CTRL);                    // CTRL: output
  PORTA |= _BV(BIT_SDA) | _BV(BIT_SCL);     // SDA and SCL: input with pull-up
  PUEA |= _BV(BIT_SDA) | _BV(BIT_SCL);
  cutPower();

  // use internal 1.1V reference
  analogReference(INTERNAL1V1);

  // initlize registers
  initializeRegisters();
  resetFlags &= 0x0F;
  if (resetFlags & _BV(WDRF)) {
    resetFlags |= (currentSite << 4);   // the code section that was running when the watchdog reset the MCU
  }
  i2cReg[I2C_RESET_FLAGS] = resetFlags;
  currentSite = SITE_NONE;
  i2cReg[I2C_POWER_CUT_REASON] = CUT_REASON_STARTUP;
  updateRegister(I2C_START_COUNT, (i2cReg[I2C_START_COUNT] >= 254) ? 0 : i2cReg[I2C_START_COUNT] + 1);

  // i2c initialization
  TinyWireS.begin((i2cReg[I2C_CONF_ADDRESS] <= 0x07 || i2cReg[I2C_CONF_ADDRESS] >= 0x78) ? 0x08 : i2cReg[I2C_CONF_ADDRESS]);
  TinyWireS.onAddrReceive(addressEvent);
  TinyWireS.onReceive(receiveEvent);
  TinyWireS.onRequest(requestEvent);
  TinyWireS.onStop(stopEvent);

  // disable global interrupts
  cli();

  // enable pin change interrupts
  GIMSK = _BV (PCIE0) | _BV (PCIE1);
  PCMSK1 = _BV (PCINT8) | _BV (PCINT9);
  PCMSK0 = _BV (PCINT5);

  // enable Timer1
  timer1_enable();

  // enable watchdog
  watchdog_enable();
  
  // enable all interrupts
  sei();

  // power on or sleep
  bool defaultOn = (i2cReg[I2C_CONF_DEFAULT_ON] == 1);
  if (defaultOn) {
    delay(i2cReg[I2C_CONF_DEFAULT_ON_DELAY] * 1000);  // delay if the value is configured
    updateRegister(I2C_ACTION_REASON, REASON_POWER_CONNECTED);
    powerOn();  // power on directly
  } else {
    sleep();    // sleep and wait for button action
  }  
}


void loop() {
  // we don't put anything here
}


// initialize the registers and synchronize with EEPROM
void initializeRegisters() {
  i2cReg[I2C_CONF_ADDRESS] = 0x08;

  i2cReg[I2C_CONF_PULSE_INTERVAL] = 4;
#if IS_L3V7
  i2cReg[I2C_CONF_LOW_VOLTAGE] = 31;
#else
  i2cReg[I2C_CONF_LOW_VOLTAGE] = 255;
#endif
  i2cReg[I2C_CONF_BLINK_LED] = 100;
  i2cReg[I2C_CONF_POWER_CUT_DELAY] = 70;
  i2cReg[I2C_CONF_RECOVERY_VOLTAGE] = 255;

  i2cReg[I2C_CONF_ADJ_VIN] = 20;
  i2cReg[I2C_CONF_ADJ_VOUT] = 20;

  i2cReg[I2C_CONF_RTC_ENABLE_TC] = 0x01;

  i2cReg[I2C_CONF_BELOW_TEMP_POINT] = 0x4b;
  i2cReg[I2C_CONF_OVER_TEMP_POINT] = 0x50;

  // synchronize configuration with EEPROM
  // 255 can be a saved value (e.g. -1 degree or -0.01V), so it does not tell if a register was saved.
  // Register 0 is never saved as 255: if it is 255, the EEPROM is erased. It is saved last, in case the
  // power is lost during the first start.
  boolean erased = (EEPROM.read(I2C_ID) == 255);
  for (byte i = I2C_REG_COUNT; i > 0; i --) {
    byte index = i - 1;
    if (erased) {
      EEPROM.update(index, i2cReg[index]);
    } else {
      i2cReg[index] = EEPROM.read(index);
    }
  }

  // firmware ID and revision always come from this firmware, not from EEPROM
  i2cReg[I2C_ID] = FIRMWARE_ID;
  i2cReg[I2C_FW_REVISION] = FIRMWARE_REVISION;

  // copy some EEPROM backed data to PCF85063 and LM75B
  writeToDevice(ADDRESS_LM75B, I2C_LM75B_TOS - I2C_LM75B_TEMPERATURE, &i2cReg[I2C_CONF_OVER_TEMP_POINT], 1);
  writeToDevice(ADDRESS_LM75B, I2C_LM75B_THYST - I2C_LM75B_TEMPERATURE, &i2cReg[I2C_CONF_BELOW_TEMP_POINT], 1);
  writeToDevice(ADDRESS_RTC, I2C_RTC_OFFSET - I2C_RTC_CTRL1, &i2cReg[I2C_CONF_RTC_OFFSET], 1);
}


// enable watchdog timer: interrupt every second, and reset if the interrupt routine does not complete
void watchdog_enable() {
  cli();
  __asm__ __volatile__ ("wdr");
  WDTCSR = WATCHDOG_CONFIG;
  sei();
}


// enable timer1 (for power cut delay)
void timer1_enable() {
  // set entire TCCR1A and TCCR1B register to 0
  TCCR1A = 0;
  TCCR1B = 0;
  
  // set 1024 prescaler
  bitSet(TCCR1B, CS12);
  bitSet(TCCR1B, CS10);

  // clear overflow interrupt flag
  bitSet(TIFR1, TOV1);

  // set timer counter
  TCNT1 = getPowerCutPreloadTimer(true);

  // enable Timer1 overflow interrupt
  bitSet(TIMSK1, TOIE1);
}


// disable timer1
void timer1_disable() {
  // disable Timer1 overflow interrupt
  bitClear(TIMSK1, TOIE1);
}


// put MCU into sleep to save power
void sleep() {
  timer1_disable();                       // disable Timer1
  ADCSRA &= ~_BV(ADEN);                   // ADC off
  set_sleep_mode(SLEEP_MODE_PWR_DOWN);    // power-down mode 
  sleep_enable();                         // sets the Sleep Enable bit in the MCUCR Register (SE BIT)
  
  GIMSK = _BV (PCIE1);                    // only enable interrupt for switch (PCINT9)
  PCMSK1 = _BV (PCINT9);
  sei();

  wakeupByWatchdog = true;
  watchdogTicked = false;
  do {
    // in power-down only the I2C address match wakes the MCU up: the rest of a transaction (data, stop) would
    // wait for the next wake-up with SCL held low, and the master times out. Use idle mode until it ends.
    cli();
    set_sleep_mode(i2cActive ? SLEEP_MODE_IDLE : SLEEP_MODE_PWR_DOWN);
    sei();
    sleep_cpu();                          // sleep
    // an I2C transaction also wakes the MCU up: do the work below only once per watchdog interrupt (1 second)
    if (wakeupByWatchdog && watchdogTicked) {
      watchdogTicked = false;

      boolean guaranteedWake = false;
      unsigned long guaranteedWakeThreshold = (i2cReg[I2C_CONF_GUARANTEED_WAKE] & 0x7F);
      if (guaranteedWakeThreshold > 0) {
        guaranteedWakeCounter ++;
        if (guaranteedWakeCounter >= guaranteedWakeThreshold * ((i2cReg[I2C_CONF_GUARANTEED_WAKE] & 0x80) > 0 ? 86400 : 3600)) {
          int vin = updatePowerMode();
#if IS_L3V7
          if (i2cReg[I2C_POWER_MODE] == 0) {
            guaranteedWake = true;  // USB 5V is connected, wake up the device
          } else {
            if (vin >= VCODE(i2cReg[I2C_CONF_LOW_VOLTAGE] * 10)) {
              guaranteedWake = true; // battery voltage is not below the low-voltage threshold
            } else {
              guaranteedWakeCounter = 0; // battery voltage is too low, will try again later
            }
          }
#else
          if (i2cReg[I2C_POWER_MODE] == 0) {
            guaranteedWake = true;
          } else {
            int vrec = (i2cReg[I2C_CONF_RECOVERY_VOLTAGE] == 255) ? 0 : VCODE(i2cReg[I2C_CONF_RECOVERY_VOLTAGE] * 10);
            if (vin >= vrec) {
              guaranteedWake = true;
            } else {
              guaranteedWakeCounter = 0; // input voltage is too low, will try again later
            }
          }
#endif
        }
        if (guaranteedWake) {
          wakeupByWatchdog = false;
          updateRegister(I2C_ACTION_REASON, REASON_GUARANTEED_WAKE);  // guarantee wake up in given duration
        }
      }
      
      skipPulseCount ++;
      if (!guaranteedWake && skipPulseCount >= i2cReg[I2C_CONF_PULSE_INTERVAL]) {
        skipPulseCount = 0;

        // blink white LED
        if (i2cReg[I2C_CONF_BLINK_LED] > 0) {
          byte ms = i2cReg[I2C_CONF_BLINK_LED];
          ledOn();
          delay(ms);
          ledOff();
        }
  
        // dummy load
        if (i2cReg[I2C_CONF_DUMMY_LOAD] > 0) {
          byte ms = i2cReg[I2C_CONF_DUMMY_LOAD];
          PORTA |= _BV(BIT_CTRL);
          delay(ms);
          cutPower();
        }

#if IS_L3V7
        // update power mode, and wake up when USB 5V is connected
        byte prevMode = i2cReg[I2C_POWER_MODE];
        updatePowerMode();
        if (i2cReg[I2C_CONF_RECOVERY_VOLTAGE] != 0 && prevMode == 2 && i2cReg[I2C_POWER_MODE] == 0) {
          delay(i2cReg[I2C_CONF_DEFAULT_ON_DELAY] * 1000);
          wakeupByWatchdog = false;       // recovery when USB 5V is connected
          updateRegister(I2C_ACTION_REASON, REASON_USB_5V_CONNECTED);
        }
#else
        // update power mode and get input voltage
        int vin = updatePowerMode();
  
        // check input voltage if shutdown because of low voltage, and recovery voltage has been set
        // will skip checking I2C_LV_SHUTDOWN if I2C_CONF_LOW_VOLTAGE is set to 0xFF
        if ((i2cReg[I2C_POWER_MODE] == 1 || POWER_MODE_IGNORED)
            && (i2cReg[I2C_LV_SHUTDOWN] == 1 || i2cReg[I2C_CONF_LOW_VOLTAGE] == 255 || i2cReg[I2C_CONF_IGNORE_LV_SHUTDOWN] == 1) 
            && i2cReg[I2C_CONF_RECOVERY_VOLTAGE] != 255) {
          if (vin >= VCODE(i2cReg[I2C_CONF_RECOVERY_VOLTAGE] * 10)) {
            wakeupByWatchdog = false;       // recovery from low voltage shutdown
            updateRegister(I2C_ACTION_REASON, REASON_VOLTAGE_RESTORE);
          }
        }
#endif
      }
    }
  } while (wakeupByWatchdog);             // quit sleeping if wake up by button

  cli();                                  // disable interrupts
  sleep_disable();                        // clear SE bit
  ADCSRA |= _BV(ADEN);                    // ADC on
  timer1_enable();                        // enable Timer1

  GIMSK = _BV (PCIE0) | _BV (PCIE1);
  PCMSK1 = _BV (PCINT8) | _BV (PCINT9); 
  sei();                                  // enable all required interrupts

  // tap the button to wake up
  listenToTxd = false;
  systemIsUp = false;
  turningOff = false;
  powerOn();
  TCNT1 = getPowerCutPreloadTimer(true);
}


// cut 5V output on GPIO header 
void cutPower() {
  powerIsOn = false;
  PORTA &= ~_BV(BIT_CTRL);
  turnOffFromTXD = false;
}


// output 5V to GPIO header
void powerOn() {
  powerIsOn = true;
  skipTempShutdownCount = 0;
  guaranteedWakeCounter = 0;
  skipLowVoltageDetectCount = 0;
  PORTA |= _BV(BIT_CTRL);
  updatePowerMode();
}


// turn on white LED
void ledOn() {
  ledIsOn = true;
  DDRB |= _BV(BIT_LED);                     // output
  PORTB |= _BV(BIT_LED);                    // high
  ledUpTime = 0;
}


// turn off white LED
void ledOff() {
  PORTB &= ~_BV(BIT_LED);                   // low
  DDRB &= ~_BV(BIT_LED);                    // input, without pull-up
  ledIsOn = false;
}


// get input voltage (as a voltage code), without calibration
int getRawInputVoltage() {
  unsigned int adc;
  // when called outside interrupts (sleep loop, setup), an interrupt routine that reads the ADC must not
  // run during this conversion: it would change the channel and leave its own result in the ADC register
  ATOMIC_BLOCK(ATOMIC_RESTORESTATE) {
    adc = analogRead(PIN_VIN);
  }
  unsigned int x = adc * 4;   // adc * 190/31 = adc * 6 + adc * 4/31
  return VCODE(adc * 6 + x / 31) + (x % 31 != 0);
}


// get actual adjust value (in 10mV or 10mA) for given register
char getAdjustValue(byte regId) {
  return (char)i2cReg[regId];
}


// write a value (in 10mV or 10mA) to the integer part and decimal part registers, negative value is written as 0
void updateValueRegisters(byte index, int value) {
  unsigned int v = (value < 0) ? 0 : value;
  updateRegister(index, v / 100);
  updateRegister(index + 1, v % 100);
}


// update power mode according to input voltage, and return the calibrated input voltage (as a voltage code)
// The power mode reflects how the board is powered, so it is decided with the raw input voltage and the VIN calibration
// does not move it; the returned value is calibrated, like every input voltage compared with the low voltage and
// recovery thresholds.
int updatePowerMode() {
  byte bk = ADCSRA;
  ADCSRA |= _BV(ADEN);
  int vin = getRawInputVoltage();
  ADCSRA = bk;
#if IS_L3V7
  updateRegister(I2C_POWER_MODE, vin < VCODE(415) ? 2 : 0);   // below 4.15V (4.35V with the default calibration +0.20V)
#else
  updateRegister(I2C_POWER_MODE, (vin > VCODE(525)) ? 1 : 0);  // above 5.25V
#endif
  return vin + VCODE(getAdjustValue(I2C_CONF_ADJ_VIN));
}


#if IS_L3V7
// if USB 5V is not connected, detect low voltage
// return:  0 if detection is not performed
//          1 if low voltage is detected
//          2 if low voltage is not detected
byte detectLowVoltage() {
  lowVoltageCacheInteger = 0;
  lowVoltageCacheDecimal = 0;
  // do not detect low voltage too soon since power on
  if (skipLowVoltageDetectCount < 180) {
    return 0;
  }
  if (powerIsOn && systemIsUp 
      && (i2cReg[I2C_POWER_MODE] != 0 || POWER_MODE_IGNORED)
      && (i2cReg[I2C_LV_SHUTDOWN] == 0 || i2cReg[I2C_CONF_IGNORE_LV_SHUTDOWN] == 1)
      && i2cReg[I2C_CONF_LOW_VOLTAGE] != 255) {
    int vin = getInputVoltage();
    if (vin < VCODE(i2cReg[I2C_CONF_LOW_VOLTAGE] * 10)) {  // input voltage is below the low voltage threshold
      lowVoltageCacheInteger = i2cReg[I2C_VOLTAGE_IN_I];
      lowVoltageCacheDecimal = i2cReg[I2C_VOLTAGE_IN_D];
      updateRegister(I2C_LV_SHUTDOWN, 1);
      updateRegister(I2C_ACTION_REASON, REASON_LOW_VOLTAGE);
      emulateButtonClick();
      return 1;
    }
    return 2;
  } else {
    return 0;
  }
}


// get input voltage (as a voltage code), will return cached low voltage values if that exists
int getInputVoltage() {
  if (lowVoltageCacheInteger == 0 && lowVoltageCacheDecimal == 0) {
    int v = getInputVoltageWithoutUpdateReg();
    updateValueRegisters(I2C_VOLTAGE_IN_I, v >> 1);   // code / 2 = value in 10mV, rounded down
    return v;
  } else {
    return VCODE(lowVoltageCacheInteger * 100 + lowVoltageCacheDecimal);
  }
}


// get input voltage (as a voltage code), without caching and do not update the register
int getInputVoltageWithoutUpdateReg() {
  return getRawInputVoltage() + VCODE(getAdjustValue(I2C_CONF_ADJ_VIN));
}
#else
// get input voltage (as a voltage code), will return cached low voltage values if that exists
int getInputVoltage() {
  if (lowVoltageCacheInteger == 0) {
    int v = getRawInputVoltage() + VCODE(getAdjustValue(I2C_CONF_ADJ_VIN));
    updateValueRegisters(I2C_VOLTAGE_IN_I, v >> 1);   // code / 2 = value in 10mV, rounded down
    return v;
  } else {
    return VCODE(lowVoltageCacheInteger * 100 + lowVoltageCacheDecimal);
  }
}
#endif


// get output voltage and update the registers
// Vout = VOUT - VK, in 10mV: adcVout * 190/31 - adcVk * 110/1023 = adcVout * 6 + (adcVout * 12 - adcVk * 10) / 93
void getOutputVoltage() {
  unsigned int vout = analogRead(PIN_VOUT);
  unsigned int vk = analogRead(PIN_VK);
  // adding 10323 (= 93 * 111) keeps the dividend positive, so the division rounds down
  int v = vout * 6 + (vout * 12 + 10323 - vk * 10) / 93 - 111 + getAdjustValue(I2C_CONF_ADJ_VOUT);
  updateValueRegisters(I2C_VOLTAGE_OUT_I, v);
}


// get output current and update the registers
// Iout = VK / 0.05ohm, in 10mA: adcVk * 1.1/1023 / 0.05 * 100 = adcVk * 200/93 = adcVk * 2 + adcVk * 14/93
void getOutputCurrent() {
  unsigned int vk = analogRead(PIN_VK);
  int i = vk * 2 + vk * 14 / 93 + getAdjustValue(I2C_CONF_ADJ_IOUT);
  updateValueRegisters(I2C_CURRENT_OUT_I, i);
}


// get temperature, or TEMPERATURE_UNKNOWN if LM75B does not respond
char getTemperature() {
  int data = readFromDevice(ADDRESS_LM75B, I2C_LM75B_TEMPERATURE - I2C_LM75B_TEMPERATURE);
  return (data < 0) ? TEMPERATURE_UNKNOWN : data;
}


// get the preload timer value for power cut
unsigned int getPowerCutPreloadTimer(boolean reset) {
  if (reset) {
    powerCutDelay = i2cReg[I2C_CONF_POWER_CUT_DELAY];
  }
  unsigned int actualDelay = 0;
  if (powerCutDelay > 83) {
    actualDelay = 83;
  } else {
    actualDelay = powerCutDelay;
  }
  powerCutDelay -= actualDelay;
  return 65535 - 781 * actualDelay;
}


// receives a sequence of start|address|direction bit from i2c master
boolean addressEvent(uint16_t slaveAddress, uint8_t startCount) {
  i2cActive = true;
  i2cActiveTicks = 0;
  if (startCount > 0 && TinyWireS.available()) {
    i2cIndex = TinyWireS.read();
  }
  return true;
}


// stop condition after the master read from this device
void stopEvent() {
  i2cActive = false;
}


// receives a sequence of data from i2c master (master writes to this device)
void receiveEvent(int count) {
  byte prevSite = currentSite;
  currentSite = SITE_I2C_RECEIVE;

  if (TinyWireS.available()) {
    i2cIndex = TinyWireS.read();
  }

  // without data, the master only selects the register to read it in the next transaction
  if (TinyWireS.available()) {
    if (i2cIndex >= I2C_LM75B_TEMPERATURE && i2cIndex <= I2C_LM75B_TOS) {  // mapped to LM75B's register
      softWireMaster.beginTransmission(ADDRESS_LM75B);
      softWireMaster.write(i2cIndex - I2C_LM75B_TEMPERATURE);
      if (i2cIndex == I2C_LM75B_CONF) {
        softWireMaster.write(TinyWireS.read());
      } else if (i2cIndex != I2C_LM75B_TEMPERATURE) {
        softWireMaster.write(TinyWireS.read());
        softWireMaster.write(TinyWireS.read());
      }
      softWireMaster.endTransmission();    
    } else if (i2cIndex >= I2C_RTC_CTRL1 && i2cIndex <= I2C_RTC_TIMER_MODE) {  // mapped to RTC's register
      softWireMaster.beginTransmission(ADDRESS_RTC);
      softWireMaster.write(i2cIndex - I2C_RTC_CTRL1);
      softWireMaster.write(TinyWireS.read());
      softWireMaster.endTransmission();
    } else if (i2cIndex >= I2C_CONF_ADDRESS && i2cIndex < I2C_REG_COUNT) {  // non-virtual, writable i2c register
      // clear alarm triggered flag if alam is changed
      if (i2cIndex >= I2C_CONF_SECOND_ALARM1 && i2cIndex <= I2C_CONF_WEEKDAY_ALARM1) {
        updateRegister(I2C_ALARM1_TRIGGERED, 0);
      }
      if (i2cIndex >= I2C_CONF_SECOND_ALARM2 && i2cIndex <= I2C_CONF_WEEKDAY_ALARM2) {
        updateRegister(I2C_ALARM2_TRIGGERED, 0);
      }

      // update the register value
      updateRegister(i2cIndex, TinyWireS.read());

      // if RTC offset value is changed, immediately update to RTC
      if (i2cIndex == I2C_CONF_RTC_OFFSET) {
        writeToDevice(ADDRESS_RTC, I2C_RTC_OFFSET - I2C_RTC_CTRL1, &i2cReg[I2C_CONF_RTC_OFFSET], 1);
      }
    }
  }

  i2cActive = false;  // called at the stop condition
  currentSite = prevSite;
}


// i2c master requests data from this device (master reads from this device)
void requestEvent() {
  byte prevSite = currentSite;
  currentSite = SITE_I2C_REQUEST;

  // the ADC is off while sleeping (I2C wakes the MCU up): turn it on for the measurement and restore it
  byte bk = ADCSRA;
  ADCSRA |= _BV(ADEN);
  switch (i2cIndex) {
    case I2C_VOLTAGE_IN_I:
      getInputVoltage();
      break;
    case I2C_VOLTAGE_OUT_I:
      getOutputVoltage();
      break;
    case I2C_CURRENT_OUT_I:
      getOutputCurrent();
      break;
    case I2C_POWER_MODE:
      updatePowerMode();
      break;
  }
  ADCSRA = bk;

  if (i2cIndex >= I2C_LM75B_TEMPERATURE && i2cIndex <= I2C_LM75B_TOS) {  // mapped to LM75B's register
    softWireMaster.beginTransmission(ADDRESS_LM75B);
    softWireMaster.write(i2cIndex - I2C_LM75B_TEMPERATURE);
    if (i2cIndex == I2C_LM75B_CONF) {
      softWireMaster.requestFrom(ADDRESS_LM75B, 1);
      TinyWireS.write(softWireMaster.read());
    } else {
      softWireMaster.requestFrom(ADDRESS_LM75B, 2);
      TinyWireS.write(softWireMaster.read());
      TinyWireS.write(softWireMaster.read());
      softWireMaster.endTransmission();
    }
  } else if (i2cIndex >= I2C_RTC_CTRL1 && i2cIndex <= I2C_RTC_TIMER_MODE) {  // mapped to RTC's register
    softWireMaster.beginTransmission(ADDRESS_RTC);
    softWireMaster.write(i2cIndex - I2C_RTC_CTRL1);
    softWireMaster.requestFrom(ADDRESS_RTC, 1);
    TinyWireS.write(softWireMaster.read());
    softWireMaster.endTransmission();
  } else {
    TinyWireS.write(i2cReg[i2cIndex]);  // direct i2c register
  }

  currentSite = prevSite;
}


// watchdog interrupt routine
ISR (WDT_vect) {
  byte prevSite = currentSite;

  watchdogTicked = true;

  // the stop condition of an I2C transaction was missed (e.g. bus error): give up waiting for it
  if (i2cActive && ++i2cActiveTicks >= 2) {
    i2cActive = false;
  }

  // turn off white LED after delay
  currentSite = SITE_WDT_LED;
  ledUpTime++;
  if (ledUpTime == 3) {
    ledUpTime = 0;
    ledOff();
  }

#if IS_L3V7
  // update power mode
  currentSite = SITE_WDT_POWER_MODE;
  if (powerIsOn) {
    updatePowerMode();
  }

  // detect low voltage
  currentSite = SITE_WDT_LOW_VOLTAGE;
  if (skipLowVoltageDetectCount < 255) {
    skipLowVoltageDetectCount ++;
  }
  detectLowVoltage();
#else
  // process low voltage
  currentSite = SITE_WDT_LOW_VOLTAGE;
  if (skipLowVoltageDetectCount < 255) {
    skipLowVoltageDetectCount ++;
  }
  processLowVoltageIfNeeded();
#endif

  // handle temperature related actions
  currentSite = SITE_WDT_TEMPERATURE;
  handleTemperatureActtonsIfNeeded();

  // process RTC alarms
  currentSite = SITE_WDT_ALARM;
  saveLowVoltageFlagIfDue();
  processAlarmIfNeeded();

  // adjust RTC
  currentSite = SITE_WDT_ADJUST_RTC;
  adjustRTCIfNeeded();

  // process delayed Alarm1 (startup)
  currentSite = SITE_WDT_DELAYED_ALARM1;
  if (!powerIsOn && alarm1Delayed > 0) {
    alarm1Delayed ++;
    if (alarm1Delayed == 4) {
      alarm1Delayed = 0;
      updateRegister(I2C_ACTION_REASON, REASON_ALARM1_DELAYED);
      emulateButtonClick();
    }
  }

  currentSite = prevSite;

  // completed: allow the next interrupt (otherwise the next time-out resets the MCU)
  WDTCSR = WATCHDOG_CONFIG;
}


// pin state change interrupt routine for PCINT0_vect (PCINT0~7) 
ISR (PCINT0_vect) {
  byte prevSite = currentSite;
  currentSite = SITE_TXD;

  if (PINA & _BV(BIT_TX_UP)) {
    if (!listenToTxd) {
      // start listen to TXD pin;
      listenToTxd = true;
    }
  } else {
    if (listenToTxd && systemIsUp) {
     listenToTxd = false;
     systemIsUp = false;
     turningOff = true;
     turnOffFromTXD = true;
     ledOff(); // turn off the white LED
     TCNT1 = getPowerCutPreloadTimer(true);
    }
  }

  currentSite = prevSite;
}


// pin state change interrupt routine for PCINT1_vect (PCINT8~15)
ISR (PCINT1_vect) {
  byte prevSite = currentSite;
  currentSite = SITE_BUTTON_SYS_UP;

  byte button = (PINB & _BV(BIT_BUTTON)) ? 1 : 0;
  byte systemUp = (PINB & _BV(BIT_SYS_UP)) ? 1 : 0;

  if (button != lastButton) {
    if (button == 0) {   // button is pressed, PCINT9
      // restore from emulated button clicking: input with pull-up
      PORTB |= _BV(BIT_BUTTON);
      DDRB &= ~_BV(BIT_BUTTON);
      PUEB |= _BV(BIT_BUTTON);
      
      // turn on the white LED
      ledOn();
      
      if (!buttonPressed) {
        buttonPressed = true;
        if (!isButtonClickEmulated) {
          updateRegister(I2C_ACTION_REASON, REASON_CLICK);
        }
        if (powerIsOn) {
          if (systemIsUp) {
            turningOff = true;
            systemIsUp = false;
          }
        } else {
          wakeupByWatchdog = false; // will quit sleeping
          powerOn();
        }
      }
      TCNT1 = getPowerCutPreloadTimer(true);
      isButtonClickEmulated = false;
    } else {  // button is released
      buttonPressed = false;
    } 
  }
  
  if (systemUp != lastSystemUp) {
    // after a reboot, SYS_UP can arrive before the power cut delay ends
    if (!ledIsOn && powerIsOn && !systemIsUp && systemUp == 1 && (!turningOff || cancelPowerCutIfRebooting()))  {  // system is up, PCINT8
      // clear the low-voltage shutdown flag when sys_up signal arrives
      updateRegister(I2C_LV_SHUTDOWN, 0);
    
      // mark system is up
      systemIsUp = true;
    }
  }

  lastButton = button;
  lastSystemUp = systemUp;

  currentSite = prevSite;
}


// timer1 overflow interrupt routine
ISR (TIM1_OVF_vect) {
  byte prevSite = currentSite;
  currentSite = SITE_TIMER1;

  if (powerCutDelay == 0) {
    // cut the power after delay
    TCNT1 = getPowerCutPreloadTimer(true);
    forcePowerCutIfNeeded();
    if (turningOff && !cancelPowerCutIfRebooting()) {  // cut the power and enter sleep
      i2cReg[I2C_POWER_CUT_REASON] = CUT_REASON_SHUTDOWN;
      cutPower();
      sleep();
    }
  } else {
    TCNT1 = getPowerCutPreloadTimer(false);
    forcePowerCutIfNeeded();
  }

  currentSite = prevSite;
}


// if TXD went low but is high again, Raspberry Pi is rebooting: do not cut the power and return true
// the white LED must stay off here, it uses the same pin as SYS_UP
boolean cancelPowerCutIfRebooting() {
  if (!turnOffFromTXD || !(PINA & _BV(BIT_TX_UP))) {
    return false;
  }
  turningOff = false;
  turnOffFromTXD = false;
  updateRegister(I2C_ACTION_REASON, REASON_REBOOT);
  return true;
}


// update I2C register and save to EEPROM
// the measured values (registers 1-6) are not saved: they change all the time and would wear out the EEPROM,
// and they are measured again when the integer part register is read
void updateRegister(byte index, byte value) {
  i2cReg[index] = value;
  if (index > I2C_CURRENT_OUT_D && index < I2C_REG_COUNT) {
    EEPROM.update(index, value);
  }
}


// emulate button clicking
void emulateButtonClick() {
  isButtonClickEmulated = true;
  PUEB &= ~_BV(BIT_BUTTON);                 // output low
  DDRB |= _BV(BIT_BUTTON);
  PORTB &= ~_BV(BIT_BUTTON);
}


// temporarily turn on ADC to get input voltage (as a voltage code)
int turnOnAdcAndGetInputVoltage() {
  byte bk = ADCSRA;
  ADCSRA |= _BV(ADEN);
#if IS_L3V7
  int vin = getInputVoltageWithoutUpdateReg();
#else
  int vin = getInputVoltage();
#endif
  ADCSRA = bk;
  return vin;
}


// check wether alarm can be triggered
boolean canTriggerAlarm() {
  // in power mode 0 the input voltage is not checked, unless I2C_CONF_IGNORE_POWER_MODE is set and honored (as for
  // low voltage shutdown and recovery)
  if (powerIsOn || (i2cReg[I2C_POWER_MODE] == 0 && !POWER_MODE_IGNORED)) {
    return true;
  }
  int vin = turnOnAdcAndGetInputVoltage();
  int vlow = VCODE(i2cReg[I2C_CONF_LOW_VOLTAGE] * 10);
  // below the threshold: vin < vlow; recovered: vin >= vrec (as in the low voltage detection and the sleep loop)
  if (i2cReg[I2C_LV_SHUTDOWN] == 1) {
#if IS_L3V7
    if (vin >= vlow) {
      return true;
    }
#else
    if (vin >= vlow) {
      int vrec = VCODE(i2cReg[I2C_CONF_RECOVERY_VOLTAGE] * 10);
      if (i2cReg[I2C_CONF_RECOVERY_VOLTAGE] == 255 || vin >= vrec) {
        return true;
      }
    }
#endif
  } else {
    if (vin >= vlow || i2cReg[I2C_CONF_LOW_VOLTAGE] == 255) {
      return true;
    } else {
      // Vin dropped under Vlow after shutdown: set the flag now, and save it to EEPROM later
      i2cReg[I2C_LV_SHUTDOWN] = 1;
      lvFlagSaveCountdown = LV_FLAG_SAVE_DELAY;
    }
  }
  return false;
}


// save the low-voltage flag set by canTriggerAlarm() to EEPROM, if it is still set when the delay ends
void saveLowVoltageFlagIfDue() {
  if (lvFlagSaveCountdown > 0) {
    lvFlagSaveCountdown --;
    if (lvFlagSaveCountdown == 0 && i2cReg[I2C_LV_SHUTDOWN] == 1) {
      updateRegister(I2C_LV_SHUTDOWN, 1);
    }
  }
}


// process the alarm from RTC, if exists
void processAlarmIfNeeded() {
  // get current time from RTC
  byte seconds = bcd2dec(readFromDevice(ADDRESS_RTC, I2C_RTC_SECONDS - I2C_RTC_CTRL1) & 0x7F);
  byte minutes = bcd2dec(readFromDevice(ADDRESS_RTC, I2C_RTC_MINUTES - I2C_RTC_CTRL1));
  byte hours = bcd2dec(readFromDevice(ADDRESS_RTC, I2C_RTC_HOURS - I2C_RTC_CTRL1));
  byte date = bcd2dec(readFromDevice(ADDRESS_RTC, I2C_RTC_DAYS - I2C_RTC_CTRL1));
  long cur_ts = getTimestamp(date, hours, minutes, seconds);
  
  // get startup (alarm1) time
  seconds = bcd2dec(i2cReg[I2C_CONF_SECOND_ALARM1]);
  minutes = bcd2dec(i2cReg[I2C_CONF_MINUTE_ALARM1]);
  hours = bcd2dec(i2cReg[I2C_CONF_HOUR_ALARM1]);
  date = bcd2dec(i2cReg[I2C_CONF_DAY_ALARM1]);
  long alarm1_ts = getTimestamp(date, hours, minutes, seconds);

  // get shutdown (alarm2) time
  seconds = bcd2dec(i2cReg[I2C_CONF_SECOND_ALARM2]);
  minutes = bcd2dec(i2cReg[I2C_CONF_MINUTE_ALARM2]);
  hours = bcd2dec(i2cReg[I2C_CONF_HOUR_ALARM2]);
  date = bcd2dec(i2cReg[I2C_CONF_DAY_ALARM2]);
  long alarm2_ts = getTimestamp(date, hours, minutes, seconds);

  boolean canTrigger = canTriggerAlarm();
  boolean alarm1HasTriggered = (alarm1_ts == 0 || i2cReg[I2C_ALARM1_TRIGGERED] == 1);
  boolean alarm2HasTriggered = (alarm2_ts == 0 || i2cReg[I2C_ALARM2_TRIGGERED] == 1);

  long overdue_alarm1 = cur_ts - alarm1_ts;
  long overdue_alarm2 = cur_ts - alarm2_ts;
  
  if (canTrigger && !alarm1HasTriggered && overdue_alarm1 >= 0 && overdue_alarm1 < 2) {  // Alarm 1: startup
    updateRegister(I2C_ALARM1_TRIGGERED, 1);
    updateRegister(I2C_CONF_FLAG_ALARM1, 1);
    if (!powerIsOn) {
      updateRegister(I2C_ACTION_REASON, REASON_ALARM1);
      emulateButtonClick();
    } else {
      // power is not cut yet, will power on later if alarm1 delay is allowed
      if ((i2cReg[I2C_CONF_MISC] & 0x01) == 0) {
        alarm1Delayed = 1;
      }
    }
  } else if (canTrigger && !alarm2HasTriggered && overdue_alarm2 >= 0 && overdue_alarm2 < 2) {  // Alarm 2: shutdown
    updateRegister(I2C_ALARM2_TRIGGERED, 1);
    updateRegister(I2C_CONF_FLAG_ALARM2, 1);
    if (powerIsOn && !turningOff) {
      updateRegister(I2C_ACTION_REASON, REASON_ALARM2);
      emulateButtonClick();
      turningOff = true;
      systemIsUp = false;
    }
  } else if (!alarm1HasTriggered && overdue_alarm1 < 0 && overdue_alarm1 >= -2) {
    reset_rtc_alarm();
    copyAlarm(I2C_CONF_SECOND_ALARM1);
  } else if (!alarm2HasTriggered && overdue_alarm2 < 0 && overdue_alarm2 >= -2) {
    reset_rtc_alarm();
    copyAlarm(I2C_CONF_SECOND_ALARM2);
  }
}


// enable alarm and clear the alarm flag (if exists)
void reset_rtc_alarm() {
  byte data = 0x80;
  writeToDevice(ADDRESS_RTC, 0x01, &data, 1);
}


// copy alarm data to RTC's alarm registers
void copyAlarm(byte offset) {
  for (byte i = 0; i < 4; i ++) {
    writeToDevice(ADDRESS_RTC, 0x0B + i, &i2cReg[offset + i], 1);
  }
}


// handle temperature related actions (if configured)
void handleTemperatureActtonsIfNeeded() {
  // this counter makes sure not turning off your Pi too quickly
  if (skipTempShutdownCount < 120) {
    skipTempShutdownCount ++;
  }
  char t = getTemperature();
  if (t == TEMPERATURE_UNKNOWN) {
    return;
  }
  char ot = i2cReg[I2C_CONF_OVER_TEMP_POINT];
  char ht = i2cReg[I2C_CONF_BELOW_TEMP_POINT];
  if (t > ot) {
    if (i2cReg[I2C_CONF_OVER_TEMP_ACTION] == 1) {
      updateRegister(I2C_ACTION_REASON, REASON_OVER_TEMPERATURE);
      turnOffIfPowerOn();
    } else if (i2cReg[I2C_CONF_OVER_TEMP_ACTION] == 2) {
      updateRegister(I2C_ACTION_REASON, REASON_OVER_TEMPERATURE);
      turnOnIfPowerOff();
    }
  } else if (t < ht) {
    if (i2cReg[I2C_CONF_BELOW_TEMP_ACTION] == 1) {
      updateRegister(I2C_ACTION_REASON, REASON_BELOW_TEMPERATURE);
      turnOffIfPowerOn();
    } else if (i2cReg[I2C_CONF_BELOW_TEMP_ACTION] == 2) {
      updateRegister(I2C_ACTION_REASON, REASON_BELOW_TEMPERATURE);
      turnOnIfPowerOff();
    }
  }
}


#if !IS_L3V7
// process low voltage
void processLowVoltageIfNeeded() {
  lowVoltageCacheInteger = 0;
  // do not detect low voltage too soon since power on
  if (skipLowVoltageDetectCount < 180) {
    return;
  }
  // if input voltage is not fixed 5V, detect low voltage
  if (powerIsOn && systemIsUp 
      && (i2cReg[I2C_POWER_MODE] == 1 || POWER_MODE_IGNORED)
      && (i2cReg[I2C_LV_SHUTDOWN] == 0 || i2cReg[I2C_CONF_IGNORE_LV_SHUTDOWN] == 1)
      && i2cReg[I2C_CONF_LOW_VOLTAGE] != 255) {
    int vin = getInputVoltage();
    if (vin < VCODE(i2cReg[I2C_CONF_LOW_VOLTAGE] * 10)) {  // input voltage is below the low voltage threshold
      lowVoltageCacheInteger = i2cReg[I2C_VOLTAGE_IN_I];
      lowVoltageCacheDecimal = i2cReg[I2C_VOLTAGE_IN_D];
      updateRegister(I2C_LV_SHUTDOWN, 1);
      updateRegister(I2C_ACTION_REASON, REASON_LOW_VOLTAGE);
      emulateButtonClick();
      turningOff = true;
      systemIsUp = false;
    }
  }
}
#endif


// turn off Raspberry Pi only if it is on
void turnOffIfPowerOn() {
  if (skipTempShutdownCount >= 120 && powerIsOn && !turningOff) {
    emulateButtonClick();
    turningOff = true;
    systemIsUp = false;
  }
}


// turn on Raspberry Pi only if it is off
void turnOnIfPowerOff() {
   if (!powerIsOn) {
    emulateButtonClick();
  }
}


// software I2C master read data from device on internal I2C bus, returns -1 if the device does not respond
int readFromDevice(byte address, byte index) {
  softWireMaster.beginTransmission(address);
  softWireMaster.write(index);
  softWireMaster.requestFrom((int)address, 1);
  int data = softWireMaster.read();
  if (softWireMaster.endTransmission() != 0) {
    data = -1;
  }
  return data;
}


// software I2C master write data to device on internal I2C bus
void writeToDevice(byte address, byte index, byte* data, byte count) {
  softWireMaster.beginTransmission(address);
  softWireMaster.write(index);
  for (byte i = 0; i < count; i ++) {
    softWireMaster.write(data[i]);
  }
  softWireMaster.endTransmission();
}


// convert BCD data to DEC data
byte bcd2dec(byte bcd) {
  return (bcd / 16 * 10) + (bcd % 16);
}


// get timestamp for given date and time
long getTimestamp(byte date, byte hours, byte minutes, byte seconds) {
  return (long)date * 86400 + (long)hours * 3600 + (long)minutes * 60 + seconds;
}


// force power cut, if button is pressed and hold for a few seconds
void forcePowerCutIfNeeded() {
 if (buttonPressed && !(PINB & _BV(BIT_BUTTON))) {
    systemIsUp = false;
    i2cReg[I2C_POWER_CUT_REASON] = CUT_REASON_FORCED;
    cutPower();
    sleep();
  }
}


// adjust the RTC with offset value and the temperature compensation data (when TC is enabled)
void adjustRTCIfNeeded() {
  skipAdjustRtcCount ++;
  if (skipAdjustRtcCount == 255) {  // no need to adjust too frequently
    skipAdjustRtcCount = 0;
  
    if (i2cReg[I2C_CONF_RTC_ENABLE_TC] == 1) {
      char t = getTemperature();
      if (t == TEMPERATURE_UNKNOWN) {  // keep the present offset
        return;
      }
      char adj = 0;
      // same results as the previous floating-point formulas (rounded toward zero):
      //   t < 26:       (t - 26) * 0.126728111 = -(26 - t) * 55 / 434
      //   32 < t <= 42: (t - 32) * -0.092165899 is between -0.93 and -0.09, always rounded to 0
      //   t > 42:       -0.921658986 + (t - 42) * -0.276497696 = -(200 + (t - 42) * 60) / 217
      if (t < 26) {
        adj = -(char)((unsigned int)(26 - t) * 55 / 434);
      } else if (t > 42) {
        adj = -(char)((200 + (unsigned int)(t - 42) * 60) / 217);
      }
      byte data = value2Offset(offset2Value(i2cReg[I2C_CONF_RTC_OFFSET]) + adj);
      writeToDevice(ADDRESS_RTC, I2C_RTC_OFFSET - I2C_RTC_CTRL1, &data, 1);
    } else {
      writeToDevice(ADDRESS_RTC, I2C_RTC_OFFSET - I2C_RTC_CTRL1, &i2cReg[I2C_CONF_RTC_OFFSET], 1);
    }
  }
}


// convert stored offset value to actual signed value
char offset2Value(byte offset) {
  if ( (offset & 0x40) == 0) {
    return (offset & 0x3F);
  } else {
    return (offset & 0x3F) - 0x40;
  }
}


// convert actual signed value to offset value
byte value2Offset(char value) {
  if (value >= 0) {
    return (byte)value;
  } else {
    return (0x80 + value);
  }
}
