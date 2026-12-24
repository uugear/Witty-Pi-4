#!/bin/bash
# file: utilities.sh
#
# This script provides some useful utility functions
#

# use a UTF-8 locale with "." as the decimal point (for printf, and the symbols in the menus): en_GB.UTF-8, which
# install.sh installs, or C.UTF-8 if en_GB.UTF-8 is not available (e.g. on a system set up differently); naming a
# missing locale in LC_ALL would leave the user's locale in effect, where printf may expect "," (e.g. nl_NL)
_locales=$(locale -a 2>/dev/null)
if grep -qix 'en_gb\.utf-\?8' <<< "$_locales"; then
  export LC_ALL=en_GB.UTF-8
elif grep -qix 'c\.utf-\?8' <<< "$_locales"; then
  export LC_ALL=C.UTF-8
else
  export LC_ALL=C
fi
unset _locales

if [ -z ${I2C_MC_ADDRESS+x} ]; then
  readonly I2C_MC_ADDRESS=0x08

  readonly I2C_BUS=1

  readonly I2C_ID=0
  readonly I2C_VOLTAGE_IN_I=1
  readonly I2C_VOLTAGE_IN_D=2
  readonly I2C_VOLTAGE_OUT_I=3
  readonly I2C_VOLTAGE_OUT_D=4
  readonly I2C_CURRENT_OUT_I=5
  readonly I2C_CURRENT_OUT_D=6
  readonly I2C_POWER_MODE=7
  readonly I2C_LV_SHUTDOWN=8
  readonly I2C_ALARM1_TRIGGERED=9
  readonly I2C_ALARM2_TRIGGERED=10
  readonly I2C_ACTION_REASON=11
  readonly I2C_FW_REVISION=12
  readonly I2C_RESET_FLAGS=13         # firmware revision 8 or later
  readonly I2C_POWER_CUT_REASON=14    # firmware revision 8 or later
  readonly I2C_START_COUNT=15         # firmware revision 8 or later

  # the recovery voltage threshold must be at least this much above the low voltage threshold (in 0.1V)
  readonly MIN_RECOVERY_GAP=5

  readonly I2C_CONF_ADDRESS=16
  readonly I2C_CONF_DEFAULT_ON=17
  readonly I2C_CONF_PULSE_INTERVAL=18
  readonly I2C_CONF_LOW_VOLTAGE=19
  readonly I2C_CONF_BLINK_LED=20
  readonly I2C_CONF_POWER_CUT_DELAY=21
  readonly I2C_CONF_RECOVERY_VOLTAGE=22
  readonly I2C_CONF_DUMMY_LOAD=23
  readonly I2C_CONF_ADJ_VIN=24
  readonly I2C_CONF_ADJ_VOUT=25
  readonly I2C_CONF_ADJ_IOUT=26

  readonly I2C_CONF_SECOND_ALARM1=27
  readonly I2C_CONF_MINUTE_ALARM1=28
  readonly I2C_CONF_HOUR_ALARM1=29
  readonly I2C_CONF_DAY_ALARM1=30
  readonly I2C_CONF_WEEKDAY_ALARM1=31

  readonly I2C_CONF_SECOND_ALARM2=32
  readonly I2C_CONF_MINUTE_ALARM2=33
  readonly I2C_CONF_HOUR_ALARM2=34
  readonly I2C_CONF_DAY_ALARM2=35
  readonly I2C_CONF_WEEKDAY_ALARM2=36

  readonly I2C_CONF_RTC_OFFSET=37
  readonly I2C_CONF_RTC_ENABLE_TC=38
  readonly I2C_CONF_FLAG_ALARM1=39
  readonly I2C_CONF_FLAG_ALARM2=40

  readonly I2C_CONF_IGNORE_POWER_MODE=41
  readonly I2C_CONF_IGNORE_LV_SHUTDOWN=42

  readonly I2C_CONF_BELOW_TEMP_ACTION=43
  readonly I2C_CONF_BELOW_TEMP_POINT=44
  readonly I2C_CONF_OVER_TEMP_ACTION=45
  readonly I2C_CONF_OVER_TEMP_POINT=46
  readonly I2C_CONF_DEFAULT_ON_DELAY=47

  readonly I2C_LM75B_TEMPERATURE=50
  readonly I2C_LM75B_CONF=51
  readonly I2C_LM75B_THYST=52
  readonly I2C_LM75B_TOS=53

  readonly I2C_RTC_CTRL1=54
  readonly I2C_RTC_CTRL2=55
  readonly I2C_RTC_OFFSET=56
  readonly I2C_RTC_RAM_BYTE=57
  readonly I2C_RTC_SECONDS=58
  readonly I2C_RTC_MINUTES=59
  readonly I2C_RTC_HOURS=60
  readonly I2C_RTC_DAYS=61
  readonly I2C_RTC_WEEKDAYS=62
  readonly I2C_RTC_MONTHS=63
  readonly I2C_RTC_YEARS=64
  readonly I2C_RTC_SECOND_ALARM=65
  readonly I2C_RTC_MINUTE_ALARM=66
  readonly I2C_RTC_HOUR_ALARM=67
  readonly I2C_RTC_DAY_ALARM=68
  readonly I2C_RTC_WEEKDAY_ALARM=69
  readonly I2C_RTC_TIMER_VALUE=70
  readonly I2C_RTC_TIMER_MODE=71

  readonly HALT_PIN=4    # halt by GPIO-4 (BCM naming)
  readonly SYSUP_PIN=17  # output SYS_UP signal on GPIO-17 (BCM naming)
  readonly CHRG_PIN=5    # input to detect charging status
  readonly STDBY_PIN=6   # input to detect standby status

  readonly INTERNET_SERVER='http://google.com' # check network accessibility and get network time

  # reasons for startup/shutdown
  readonly REASON_ALARM1='0x01'
  readonly REASON_ALARM2='0x02'
  readonly REASON_CLICK='0x03'
  readonly REASON_LOW_VOLTAGE='0x04'
  readonly REASON_VOLTAGE_RESTORE='0x05'
  readonly REASON_OVER_TEMPERATURE='0x06'
  readonly REASON_BELOW_TEMPERATURE='0x07'
  readonly REASON_ALARM1_DELAYED='0x08'
  readonly REASON_USB_5V_CONNECTED='0x09'
  readonly REASON_POWER_CONNECTED='0x0a'
  readonly REASON_REBOOT='0x0b'
  readonly REASON_GUARANTEED_WAKE='0x0c'

  # config file
  if [ "$(lsb_release -si)" == "Ubuntu" ]; then
    # Ubuntu
    readonly BOOT_CONFIG_FILE="/boot/firmware/usercfg.txt"
  else
    # Raspberry Pi OS ("$(lsb_release -si)" == "Debian") and others
    readonly BOOT_CONFIG_FILE="/boot/config.txt"
  fi

  TIME_UNKNOWN=0

  SOFTWARE_VERSION='4.24'
fi


one_wire_confliction()
{
  if [[ $HALT_PIN -eq 4 ]]; then
    if grep -qe "^\s*dtoverlay=w1-gpio\s*$" ${BOOT_CONFIG_FILE}; then
      return 0
    fi
    if grep -qe "^\s*dtoverlay=w1-gpio-pullup\s*$" ${BOOT_CONFIG_FILE}; then
      return 0
    fi
  fi
  if grep -qe "^\s*dtoverlay=w1-gpio,gpiopin=$HALT_PIN\s*$" ${BOOT_CONFIG_FILE}; then
    return 0
  fi
  if grep -qe "^\s*dtoverlay=w1-gpio-pullup,gpiopin=$HALT_PIN\s*$" ${BOOT_CONFIG_FILE}; then
    return 0
  fi
  return 1
}

has_internet()
{
  curl -s --head --connect-timeout 3 "$INTERNET_SERVER" > /dev/null
  return $?
}

get_network_timestamp()
{
  local t=$(curl -sI --connect-timeout 3 "$INTERNET_SERVER" | grep -i "^Date:" | sed 's/Date: //Ig' | tr -d '\r')
  if [ -n "$t" ]; then
    date -d "$t" +%s 2>/dev/null || echo -1
  else
    echo -1
  fi
}

is_mc_connected()
{
  local result=$(i2cdetect -y ${I2C_BUS})
  if [[ $result == *"$(printf '%02x' $I2C_MC_ADDRESS)"* ]] ; then
    echo 1
  else
    echo 0
  fi
}

# argument: firmware ID (register 0); prints the Witty Pi model that the firmware is built for, e.g. "Witty Pi 4 L3V7",
# or prints "Unknown" and returns 1 for an unknown ID
get_wittypi_model()
{
  case $(($1)) in
    38) echo 'Witty Pi 4';;
    54) echo 'Witty Pi 4 Mini';;
    55) echo 'Witty Pi 4 L3V7';;
    *) echo 'Unknown'; return 1;;
  esac
}

get_pi_model()
{
  IFS= read -r -d '' model </proc/device-tree/model
  echo $model;
}

get_os()
{
  echo $(hostnamectl | grep 'Operating System:' | sed 's/.*Operating System: //')
}

get_kernel()
{
  echo $(uname -sr)
}

get_arch()
{
  echo $(dpkg --print-architecture)
}

get_sys_time()
{
  echo $(date +'%Y-%m-%d %H:%M:%S %Z')
}

get_sys_timestamp()
{
  echo $(date +%s)
}

# prints 1 if RTC has bad time (year 0, or its oscillator has stopped), otherwise 0;
# prints nothing and returns 1 if RTC can not be read
rtc_has_bad_time()
{
  local sec year
  sec=$(i2c_read ${I2C_BUS} $I2C_MC_ADDRESS $I2C_RTC_SECONDS) || return 1
  year=$(i2c_read ${I2C_BUS} $I2C_MC_ADDRESS $I2C_RTC_YEARS) || return 1
  # RTC sets bit 7 of the seconds register when its oscillator stops, writing the time clears it
  if [[ $year -eq 0 ]] || (( sec & 0x80 )); then
    echo 1
  else
    echo 0
  fi
}

# prints RTC time as Unix timestamp; prints nothing and returns 1 if RTC can not be read
get_rtc_timestamp()
{
  local sec min hour date month year
  sec=$(i2c_read ${I2C_BUS} $I2C_MC_ADDRESS $I2C_RTC_SECONDS) || return 1
  min=$(i2c_read ${I2C_BUS} $I2C_MC_ADDRESS $I2C_RTC_MINUTES) || return 1
  hour=$(i2c_read ${I2C_BUS} $I2C_MC_ADDRESS $I2C_RTC_HOURS) || return 1
  date=$(i2c_read ${I2C_BUS} $I2C_MC_ADDRESS $I2C_RTC_DAYS) || return 1
  month=$(i2c_read ${I2C_BUS} $I2C_MC_ADDRESS $I2C_RTC_MONTHS) || return 1
  year=$(i2c_read ${I2C_BUS} $I2C_MC_ADDRESS $I2C_RTC_YEARS) || return 1
  sec=$(bcd2dec $((0x7F&$sec)))
  min=$(bcd2dec $min)
  hour=$(bcd2dec $hour)
  date=$(bcd2dec $date)
  month=$(bcd2dec $month)
  year=$(bcd2dec $year)
  date --date="$year-$month-$date $hour:$min:$sec" +%s
}

get_rtc_time()
{
  local rtc_ts=$(get_rtc_timestamp)
  if [ "$rtc_ts" == "" ] ; then
    echo 'N/A'
  else
    echo $(date +'%Y-%m-%d %H:%M:%S %Z' -d @$rtc_ts)
  fi
}

calc()
{
  awk "BEGIN { print $*}";
}

bcd2dec()
{
  local result=$(($1/16*10+($1&0xF)))
  echo $result
}

dec2bcd()
{
  local result=$((10#$1/10*16+(10#$1%10)))
  echo $result
}

dec2hex()
{
  printf "0x%02x" $1
}

hex2dec()
{
  printf "%d" $1
}

# prints the startup time (Alarm1) as "dd HH:MM:SS", "00 00:00:00" if it is not set;
# prints nothing and returns 1 if it can not be read
get_startup_time()
{
  local sec min hour date
  sec=$(i2c_read ${I2C_BUS} $I2C_MC_ADDRESS $I2C_CONF_SECOND_ALARM1) || return 1
  min=$(i2c_read ${I2C_BUS} $I2C_MC_ADDRESS $I2C_CONF_MINUTE_ALARM1) || return 1
  hour=$(i2c_read ${I2C_BUS} $I2C_MC_ADDRESS $I2C_CONF_HOUR_ALARM1) || return 1
  date=$(i2c_read ${I2C_BUS} $I2C_MC_ADDRESS $I2C_CONF_DAY_ALARM1) || return 1
  printf '%02d %02d:%02d:%02d\n' $(bcd2dec $date) $(bcd2dec $hour) $(bcd2dec $min) $(bcd2dec $sec)
}

# arguments: date, hour, minute, second; returns 1 if a register can not be written
set_startup_time()
{
  local failed=0
  i2c_write ${I2C_BUS} $I2C_MC_ADDRESS $I2C_CONF_SECOND_ALARM1 $(dec2bcd $4) || failed=1
  i2c_write ${I2C_BUS} $I2C_MC_ADDRESS $I2C_CONF_MINUTE_ALARM1 $(dec2bcd $3) || failed=1
  i2c_write ${I2C_BUS} $I2C_MC_ADDRESS $I2C_CONF_HOUR_ALARM1 $(dec2bcd $2) || failed=1
  i2c_write ${I2C_BUS} $I2C_MC_ADDRESS $I2C_CONF_DAY_ALARM1 $(dec2bcd $1) || failed=1
  return $failed
}

clear_startup_time()
{
  i2c_write ${I2C_BUS} $I2C_MC_ADDRESS $I2C_CONF_SECOND_ALARM1 0x00
  i2c_write ${I2C_BUS} $I2C_MC_ADDRESS $I2C_CONF_MINUTE_ALARM1 0x00
  i2c_write ${I2C_BUS} $I2C_MC_ADDRESS $I2C_CONF_HOUR_ALARM1 0x00
  i2c_write ${I2C_BUS} $I2C_MC_ADDRESS $I2C_CONF_DAY_ALARM1 0x00
}

# prints the shutdown time (Alarm2) as "dd HH:MM:SS", "00 00:00:00" if it is not set;
# prints nothing and returns 1 if it can not be read
get_shutdown_time()
{
  local sec min hour date
  sec=$(i2c_read ${I2C_BUS} $I2C_MC_ADDRESS $I2C_CONF_SECOND_ALARM2) || return 1
  min=$(i2c_read ${I2C_BUS} $I2C_MC_ADDRESS $I2C_CONF_MINUTE_ALARM2) || return 1
  hour=$(i2c_read ${I2C_BUS} $I2C_MC_ADDRESS $I2C_CONF_HOUR_ALARM2) || return 1
  date=$(i2c_read ${I2C_BUS} $I2C_MC_ADDRESS $I2C_CONF_DAY_ALARM2) || return 1
  printf '%02d %02d:%02d:%02d\n' $(bcd2dec $date) $(bcd2dec $hour) $(bcd2dec $min) $(bcd2dec $sec)
}

# arguments: date, hour, minute, second; returns 1 if a register can not be written
set_shutdown_time()
{
  local failed=0
  i2c_write ${I2C_BUS} $I2C_MC_ADDRESS $I2C_CONF_SECOND_ALARM2 $(dec2bcd $4) || failed=1
  i2c_write ${I2C_BUS} $I2C_MC_ADDRESS $I2C_CONF_MINUTE_ALARM2 $(dec2bcd $3) || failed=1
  i2c_write ${I2C_BUS} $I2C_MC_ADDRESS $I2C_CONF_HOUR_ALARM2 $(dec2bcd $2) || failed=1
  i2c_write ${I2C_BUS} $I2C_MC_ADDRESS $I2C_CONF_DAY_ALARM2 $(dec2bcd $1) || failed=1
  return $failed
}

clear_shutdown_time()
{
  i2c_write ${I2C_BUS} $I2C_MC_ADDRESS $I2C_CONF_SECOND_ALARM2 0x00
  i2c_write ${I2C_BUS} $I2C_MC_ADDRESS $I2C_CONF_MINUTE_ALARM2 0x00
  i2c_write ${I2C_BUS} $I2C_MC_ADDRESS $I2C_CONF_HOUR_ALARM2 0x00
  i2c_write ${I2C_BUS} $I2C_MC_ADDRESS $I2C_CONF_DAY_ALARM2 0x00
}

# returns 0 if commands can be run with sudo now: if sudo needs a password (e.g. Raspberry Pi OS since 6.2), it asks for
# it here, before a time is read, so the time is not set late by the time spent on the password prompt
get_root_privilege()
{
  [ "$(id -u)" -eq 0 ] || sudo -v
}

# returns 1 if the system time is not changed
net_to_system()
{
  if ! get_root_privilege; then
    log '  Can not get root privilege, system time is not changed.'
    return 1
  fi
  local net_ts=$(get_network_timestamp)
  if [[ "$net_ts" != "-1" ]]; then
    log '  Applying network time to system...'
    if ! sudo date -u -s @$net_ts >/dev/null; then
      log '  Failed to set the system time.'
      return 1
    fi
    log '  Done :-)'
  else
    log '  Can not get legit network time.'
    return 1
  fi
}

system_to_rtc()
{
  log '  Writing system time to RTC...'
  local failed=0
  local sys_ts=$(get_sys_timestamp)
  local sec=$(date -d @$sys_ts +%S)
  local min=$(date -d @$sys_ts +%M)
  local hour=$(date -d @$sys_ts +%H)
  local day=$(date -d @$sys_ts +%u)
  local date=$(date -d @$sys_ts +%d)
  local month=$(date -d @$sys_ts +%m)
  local year=$(date -d @$sys_ts +%y)
  i2c_write ${I2C_BUS} $I2C_MC_ADDRESS 58 $(dec2bcd $sec) || failed=1
  i2c_write ${I2C_BUS} $I2C_MC_ADDRESS 59 $(dec2bcd $min) || failed=1
  i2c_write ${I2C_BUS} $I2C_MC_ADDRESS 60 $(dec2bcd $hour) || failed=1
  i2c_write ${I2C_BUS} $I2C_MC_ADDRESS 61 $(dec2bcd $date) || failed=1
  i2c_write ${I2C_BUS} $I2C_MC_ADDRESS 62 $(dec2bcd $day) || failed=1
  i2c_write ${I2C_BUS} $I2C_MC_ADDRESS 63 $(dec2bcd $month) || failed=1
  i2c_write ${I2C_BUS} $I2C_MC_ADDRESS 64 $(dec2bcd $year) || failed=1
  TIME_UNKNOWN=2
  if [ $failed -ne 0 ]; then
    log '  Failed to write system time to RTC.'
    return 1
  fi
  log '  Done :-)'
}

rtc_to_system()
{
  log '  Writing RTC time to system...'
  if ! get_root_privilege; then
    log '  Can not get root privilege, system time is not changed.'
    return 1
  fi
  local rtc_ts=$(get_rtc_timestamp)
  if [ -z "$rtc_ts" ]; then
    log '  Can not read RTC time, system time is not changed.'
    return 1
  fi
  sudo timedatectl set-ntp 0 >/dev/null
  if ! sudo date -s @$rtc_ts >/dev/null; then
    log '  Failed to set the system time.'
    return 1
  fi
  TIME_UNKNOWN=0
  log '  Done :-)'
}

trim()
{
  local result=$(echo "$1" | sed -n '1h;1!H;${;g;s/^[ \t]*//g;s/[ \t]*$//g;p;}')
  echo $result
}

current_timestamp()
{
  local rtctimestamp=$(get_rtc_timestamp)
  if [ "$rtctimestamp" == "" ] ; then
    echo $(date +%s)
  else
    echo $rtctimestamp
  fi
}

wittypi_home="`dirname \"$0\"`"
wittypi_home="`( cd \"$wittypi_home\" && pwd )`"

# argument: log file; if it does not exist (e.g. deleted by the user), creates it with the owner and group of its
# directory, so the user who installed the software can still write it after root (e.g. the daemon) created it
prepare_log_file()
{
  if [ ! -e "$1" ] && [ ! -L "$1" ]; then
    touch "$1" 2>/dev/null && chown -h --reference="$(dirname "$1")" "$1" 2>/dev/null
  fi
  return 0
}

log2file()
{
  local datetime='[xxxx-xx-xx xx:xx:xx]'
  if [ $TIME_UNKNOWN -eq 0 ]; then
    datetime=$(date +'[%Y-%m-%d %H:%M:%S]')
  elif [ $TIME_UNKNOWN -eq 2 ]; then
    datetime=$(date +'<%Y-%m-%d %H:%M:%S>')
  fi
  local msg="$datetime $1"
  prepare_log_file "$wittypi_home/wittyPi.log"
  echo $msg >> "$wittypi_home/wittyPi.log"
}

log()
{
  if [ $# -gt 1 ] ; then
    echo $2 "$1"
  else
    echo "$1"
  fi
  log2file "$1"
}

# reads a byte (retries up to 3 times); prints it like 0x1f, or prints nothing and returns 1 if all attempts failed
# (the error goes to the log file and stderr, never to stdout where it would be taken as the value)
i2c_read()
{
  local retry=0
  if [ $# -gt 3 ] ; then
    retry=$4
  fi
  local result=$(i2cget -y $1 $2 $3)
  if [[ $result =~ ^0x[0-9a-fA-F]{2}$ ]] ; then
    echo $result;
  else
    retry=$(( $retry + 1 ))
    if [ $retry -eq 4 ] ; then
      log "I2C read $1 $2 $3 failed (result=$result), and no more retry." >&2
      return 1
    else
      sleep 1
      log2file "I2C read $1 $2 $3 failed (result=$result), retrying $retry ..."
      i2c_read $1 $2 $3 $retry
    fi
  fi
}

# writes a byte and reads it back (retries up to 3 times); returns 1 if all attempts failed
i2c_write()
{
  local retry=0
  if [ $# -gt 4 ] ; then
    retry=$5
  fi
  i2cset -y $1 $2 $3 $4
  local result=$(i2c_read $1 $2 $3)
  if [ "$result" != $(dec2hex "$4") ] ; then
    retry=$(( $retry + 1 ))
    if [ $retry -eq 4 ] ; then
      log "I2C write $1 $2 $3 $4 failed (result=$result), and no more retry." >&2
      return 1
    else
      sleep 1
      log2file "I2C write $1 $2 $3 $4 failed (result=$result), retrying $retry ..."
      i2c_write $1 $2 $3 $4 $retry
    fi
  fi
}

# prints the temperature in Celsius and Fahrenheit; prints N/A and returns 1 if it can not be read in 10 attempts
get_temperature()
{
  local data
  local attempt
  for attempt in 1 2 3 4 5 6 7 8 9 10; do
    data=$(i2cget -y $I2C_BUS $I2C_MC_ADDRESS $I2C_LM75B_TEMPERATURE w)
    if [[ $data =~ ^0x[0-9a-fA-F]{4}$ ]]; then
      data=$(( ((($data&0xFF)<<8)|(($data&0xFF00)>>8))>>5 ))
      if [[ $data -ge 0x400 ]] ; then
        data=$(( ($data&0x3FF)-1024 ))
      fi
      local c=$(calc $data*0.125)
      echo -n "$c$(echo $'\xc2\xb0'C)"
      if hash awk 2>/dev/null; then
        local f=$(awk "BEGIN { print $c*1.8+32 }")
        echo " / $f$(echo $'\xc2\xb0'F)"
      else
        echo ''
      fi
      return 0
    fi
    sleep 0.1
  done
  log2file "I2C read temperature failed (result=$data)"
  echo 'N/A'
  return 1
}

# prints the value with the printf format (e.g. %.2fV), or N/A if the value is empty (could not be read)
format_value()
{
  if [ -z "$1" ]; then
    echo 'N/A'
  else
    printf "$2" "$1"
  fi
}

# describes the reset flags, start count and latest power cut of the MCU (firmware revision 8 or later);
# prints nothing and returns 1 if a register can not be read
get_mcu_diagnostics()
{
  local flags reason count
  flags=$(i2c_read ${I2C_BUS} $I2C_MC_ADDRESS $I2C_RESET_FLAGS) || return 1
  reason=$(i2c_read ${I2C_BUS} $I2C_MC_ADDRESS $I2C_POWER_CUT_REASON) || return 1
  count=$(i2c_read ${I2C_BUS} $I2C_MC_ADDRESS $I2C_START_COUNT) || return 1
  local causes=''
  (( flags & 0x01 )) && causes+=', power-on'
  (( flags & 0x02 )) && causes+=', external reset'
  (( flags & 0x04 )) && causes+=', brown-out'
  if (( flags & 0x08 )); then
    # the code section that was running when the watchdog reset the MCU (SITE_xxx in the firmware)
    local sites=('main program' 'white LED' 'power mode' 'low voltage detection' 'temperature actions'
                 'RTC alarms' 'RTC offset adjustment' 'delayed startup alarm' 'I2C read' 'I2C write' 'TXD'
                 'button or SYS_UP' 'power cut delay')
    local site=$(( (flags >> 4) & 0x0F ))
    causes+=", watchdog in ${sites[$site]:-unknown section $site}"
  fi
  causes=${causes#, }
  local cuts=('none' 'MCU start-up' 'shutdown completed' 'forced by long press')
  local cut=${cuts[$(( reason ))]:-unknown ($reason)}
  echo "MCU reset flags: $flags (${causes:-none}), MCU start count: $(( count )), latest power cut: $cut"
}

clear_alarm_flags()
{
  local ctrl2=0x0
  if [ -z "$1" ]; then
    ctrl2=$(i2c_read ${I2C_BUS} $I2C_MC_ADDRESS $I2C_RTC_CTRL2)
  else
    ctrl2=$1
  fi
  ctrl2=$(($ctrl2&0xBF))
  i2c_write ${I2C_BUS} $I2C_MC_ADDRESS $I2C_RTC_CTRL2 $ctrl2
  i2c_write ${I2C_BUS} $I2C_MC_ADDRESS $I2C_CONF_FLAG_ALARM1 0
  i2c_write ${I2C_BUS} $I2C_MC_ADDRESS $I2C_CONF_FLAG_ALARM2 0
}

do_shutdown()
{
  local halt_pin=$1
  local has_mc=$2

  # restore halt pin
  gpio -g mode $halt_pin in
  gpio -g mode $halt_pin up

  # clear alarm flags
  if [ "$has_mc" == "1" ] ; then
    clear_alarm_flags
  fi

  log 'Halting all processes and then shutdown Raspberry Pi...'

  # halt everything and shutdown
  if [ ! -f /boot/wittypi.lock ]; then
    shutdown -h now
  else
    rm /boot/wittypi.lock
  fi
}

schedule_script_interrupted()
{
  local startup_time shutdown_time
  startup_time=$(get_startup_time) && shutdown_time=$(get_shutdown_time) || return 1
  if [ "$startup_time" != '00 00:00:00' ] && [ "$shutdown_time" != '00 00:00:00' ] ; then
    local st_timestamp=$(date --date="$(date +%Y-%m-)$startup_time" +%s)
    local sd_timestamp=$(date --date="$(date +%Y-%m-)$shutdown_time" +%s)
    local cur_timestamp=$(date +%s)
    if [ $st_timestamp -gt $cur_timestamp ] && [ $sd_timestamp -lt $cur_timestamp ] ; then
      return 0
    fi
  fi
  return 1
}

# the getters below print nothing and return 1 if a register can not be read
get_power_mode()
{
  local mode
  mode=$(i2c_read ${I2C_BUS} $I2C_MC_ADDRESS $I2C_POWER_MODE) || return 1
  echo $(($mode))
}

get_input_voltage()
{
  local i d
  i=$(i2c_read ${I2C_BUS} $I2C_MC_ADDRESS $I2C_VOLTAGE_IN_I) || return 1
  d=$(i2c_read ${I2C_BUS} $I2C_MC_ADDRESS $I2C_VOLTAGE_IN_D) || return 1
  calc $(($i))+$(($d))/100
}

get_output_voltage()
{
  local i d
  i=$(i2c_read ${I2C_BUS} $I2C_MC_ADDRESS $I2C_VOLTAGE_OUT_I) || return 1
  d=$(i2c_read ${I2C_BUS} $I2C_MC_ADDRESS $I2C_VOLTAGE_OUT_D) || return 1
  calc $(($i))+$(($d))/100
}

get_output_current()
{
  local i d
  i=$(i2c_read ${I2C_BUS} $I2C_MC_ADDRESS $I2C_CURRENT_OUT_I) || return 1
  d=$(i2c_read ${I2C_BUS} $I2C_MC_ADDRESS $I2C_CURRENT_OUT_D) || return 1
  calc $(($i))+$(($d))/100
}

get_low_voltage_threshold()
{
  local lowVolt
  lowVolt=$(i2c_read ${I2C_BUS} $I2C_MC_ADDRESS $I2C_CONF_LOW_VOLTAGE) || return 1
  if [ $(($lowVolt)) == 255 ]; then
    lowVolt='disabled'
  else
    lowVolt=$(calc $(($lowVolt))/10)
    lowVolt+='V'
  fi
  echo $lowVolt;
}

get_recovery_voltage_threshold()
{
  local recVolt
  recVolt=$(i2c_read ${I2C_BUS} $I2C_MC_ADDRESS $I2C_CONF_RECOVERY_VOLTAGE) || return 1
  if [ $(($recVolt)) == 255 ]; then
    recVolt='disabled'
  else
    recVolt=$(calc $(($recVolt))/10)
    recVolt+='V'
  fi
  echo $recVolt;
}

set_low_voltage_threshold()
{
  i2c_write ${I2C_BUS} $I2C_MC_ADDRESS $I2C_CONF_LOW_VOLTAGE $1
}

set_recovery_voltage_threshold()
{
  i2c_write ${I2C_BUS} $I2C_MC_ADDRESS $I2C_CONF_RECOVERY_VOLTAGE $1
}

# arguments: low voltage and recovery voltage thresholds as register values (in 0.1V, 255 = disabled);
# returns 1 if both are enabled and the recovery voltage is less than MIN_RECOVERY_GAP above the low voltage,
# where the voltage drop under load could turn the Raspberry Pi on and off repeatedly (Witty Pi 4 and Mini)
voltage_thresholds_ok()
{
  [ $1 -eq 255 ] || [ $2 -eq 255 ] || [ $(($2 - $1)) -ge $MIN_RECOVERY_GAP ]
}

# argument: value of an adjustment register (Vin, Vout or Iout); prints the adjustment in volts or amps, e.g. -0.05
# (the register holds the adjustment in 0.01V or 0.01A as a signed byte, which the firmware reads as a signed char)
adjustment_value()
{
  awk "BEGIN { v = $(($1)); if (v > 127) v -= 256; printf \"%.2f\", v / 100 }"
}

# argument: adjustment in volts or amps, from -1.27 to 1.27; prints the register value (0~255), rounded to 0.01
adjustment_register_value()
{
  awk "BEGIN { v = $1 * 100; v = (v < 0) ? int(v - 0.5) : int(v + 0.5); if (v < 0) v += 256; print v + 0 }"
}

# argument: adjustment register (Vin, Vout or Iout); prints the adjustment in volts or amps, returns 1 if it can not be read
get_adjustment()
{
  local reg
  reg=$(i2c_read ${I2C_BUS} $I2C_MC_ADDRESS $1) || return 1
  adjustment_value $reg
}

clear_low_voltage_threshold()
{
  i2c_write ${I2C_BUS} $I2C_MC_ADDRESS $I2C_CONF_LOW_VOLTAGE 0xFF
}

clear_recovery_voltage_threshold()
{
  i2c_write ${I2C_BUS} $I2C_MC_ADDRESS $I2C_CONF_RECOVERY_VOLTAGE 0xFF
}

get_over_temperature_action()
{
  local a
  a=$(i2c_read ${I2C_BUS} $I2C_MC_ADDRESS $I2C_CONF_OVER_TEMP_ACTION) || return 1
  hex2dec $a
}

get_over_temperature_point()
{
  local t
  t=$(i2c_read ${I2C_BUS} $I2C_MC_ADDRESS $I2C_LM75B_TOS) || return 1
  t=$(hex2dec $t)
  if [ $(($t>127)) == '1' ]; then
    t=$(($t-256))
  fi
  printf "%d" $t
}

get_below_temperature_action()
{
  local a
  a=$(i2c_read ${I2C_BUS} $I2C_MC_ADDRESS $I2C_CONF_BELOW_TEMP_ACTION) || return 1
  hex2dec $a
}

get_below_temperature_point()
{
  local t
  t=$(i2c_read ${I2C_BUS} $I2C_MC_ADDRESS $I2C_LM75B_THYST) || return 1
  t=$(hex2dec $t)
  if [ $(($t>127)) == '1' ]; then
    t=$(($t-256))
  fi
  printf "%d" $t
}

over_temperature_action()
{
  if [ $# -eq 0 ]; then
    # prints nothing and returns 1 if the action or the temperature point can not be read
    local action point
    action=$(get_over_temperature_action) && point=$(get_over_temperature_point) || return 1
    over_temperature_action $action $point
  else
    local action='None'
    if [ "$1" == '1' ]; then
      action='Shutdown'
    elif [ "$1" == '2' ]; then
      action='Startup'
    fi
    if [ "$action" != 'None' ]; then
      echo -n "T>$2$(echo $'\xc2\xb0'C) $(echo -e '\u2794') $action"
    fi
  fi
}

below_temperature_action()
{
  if [ $# -eq 0 ]; then
    # prints nothing and returns 1 if the action or the temperature point can not be read
    local action point
    action=$(get_below_temperature_action) && point=$(get_below_temperature_point) || return 1
    below_temperature_action $action $point
  else
    local action='None'
    if [ "$1" == '1' ]; then
      action='Shutdown'
    elif [ "$1" == '2' ]; then
      action='Startup'
    fi
    if [ "$action" != 'None' ]; then
      echo -n "T<$2$(echo $'\xc2\xb0'C) $(echo -e '\u2794') $action"
    fi
  fi
}

# the two functions below keep the action off until its temperature point is written, because the firmware
# checks the temperature every second; they return 1 if a register can not be written
set_over_temperature_action()
{
  local t=$2
  if [ $(($2<0)) == '1' ]; then
    t=$(($2+256))
  fi
  clear_over_temperature_action &&
    i2c_write ${I2C_BUS} $I2C_MC_ADDRESS $I2C_LM75B_TOS $t &&
    i2c_write ${I2C_BUS} $I2C_MC_ADDRESS $I2C_CONF_OVER_TEMP_POINT $t &&
    i2c_write ${I2C_BUS} $I2C_MC_ADDRESS $I2C_CONF_OVER_TEMP_ACTION $1
}

set_below_temperature_action()
{
  local t=$2
  if [ $(($2<0)) == '1' ]; then
    t=$(($2+256))
  fi
  clear_below_temperature_action &&
    i2c_write ${I2C_BUS} $I2C_MC_ADDRESS $I2C_LM75B_THYST $t &&
    i2c_write ${I2C_BUS} $I2C_MC_ADDRESS $I2C_CONF_BELOW_TEMP_POINT $t &&
    i2c_write ${I2C_BUS} $I2C_MC_ADDRESS $I2C_CONF_BELOW_TEMP_ACTION $1
}

clear_over_temperature_action()
{
  i2c_write ${I2C_BUS} $I2C_MC_ADDRESS $I2C_CONF_OVER_TEMP_ACTION 0x00
}

clear_below_temperature_action()
{
  i2c_write ${I2C_BUS} $I2C_MC_ADDRESS $I2C_CONF_BELOW_TEMP_ACTION 0x00
}

check_sys_and_rtc_time()
{
  local rtc_ts=$(get_rtc_timestamp)
  if [ -z "$rtc_ts" ]; then
    echo '[Warning] Can not read RTC time to check if it is synchronized with system time.'
    return
  fi
  local sys_ts=$(get_sys_timestamp)
  local delta=$((rtc_ts-sys_ts))
  if [ "${delta#-}" -gt 10 ]; then
    local rtc_t=$(date +'%Y-%m-%d %H:%M:%S %Z' -d @$rtc_ts)
    local sys_t=$(date +'%Y-%m-%d %H:%M:%S %Z' -d @$sys_ts)
    echo "[Warning] System and RTC time seems not synchronized, difference is ${delta#-}s."
    echo "System time is \"$sys_t\", while RTC time is \"$rtc_t\"."
    echo 'Please synchronize the time first.'
  fi
}
