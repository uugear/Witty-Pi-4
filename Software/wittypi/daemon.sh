#!/bin/bash
# file: daemon.sh
#
# This script should be auto started, to support WittyPi hardware
#

# get current directory
cur_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

# utilities
. "$cur_dir/utilities.sh"

# the log files belong to the user who installed the software: create them if they were deleted,
# and give back the ones that root (this daemon) created in older versions
for f in wittyPi.log schedule.log; do
  prepare_log_file "$cur_dir/$f"
  chown -h --reference="$cur_dir" "$cur_dir/$f" 2>/dev/null
done

TIME_UNKNOWN=1
log "Witty Pi daemon (v${SOFTWARE_VERSION}) is started."

# system information
os=$(get_os)
kernel=$(get_kernel)
arch=$(get_arch)
log "System: $os, Kernel: $kernel, Architecture: $arch"

# log Raspberry Pi model
pi_model=$(get_pi_model)
log "Running on $pi_model"

# check 1-wire confliction
if one_wire_confliction ; then
  log "Confliction: 1-Wire interface is enabled on GPIO-$HALT_PIN, which is also used by Witty Pi."
  log 'Witty Pi daemon can not work until you solve this confliction and reboot Raspberry Pi.'
  exit
fi

# do not run further if wiringPi is not installed
if ! hash gpio 2>/dev/null; then
  log 'Seems wiringPi is not installed, please run again the latest installation script to fix this.'
  exit
fi

# make sure the halt pin is input with internal pull up
gpio -g mode $HALT_PIN up
gpio -g mode $HALT_PIN in


# check if micro controller presents
has_mc=$(is_mc_connected)
for i in {1..5}; do
  if [ $has_mc == 1 ] ; then
    break;
  fi
  # wait for MCU ready
  log 'Witty Pi is not detected, retry in one second...'
  sleep 1
  has_mc=$(is_mc_connected)
done


if [ $has_mc == 1 ] ; then

  # log the I2C_CONF_RTC_OFFSET
  offset=$(i2c_read ${I2C_BUS} $I2C_MC_ADDRESS $I2C_CONF_RTC_OFFSET)
  log "RTC offset register has value $(format_value "$offset" %s)"

  # make sure register I2C_RTC_CTRL1 is 0
  i2c_write ${I2C_BUS} $I2C_MC_ADDRESS $I2C_RTC_CTRL1 0
  
  # synchronize system and RTC time
  bad_time=$(rtc_has_bad_time)
  if [ "$bad_time" == 1 ]; then
    log 'RTC has bad time, write system time into RTC'
    system_to_rtc
  elif [ "$bad_time" == 0 ]; then
    log 'Seems RTC has good time, write RTC time into system'
    rtc_to_system
  else
    log 'Can not read RTC, skip time synchronization'
  fi

  # check if system was shut down because of low-voltage
  recovery=$(i2c_read ${I2C_BUS} $I2C_MC_ADDRESS $I2C_LV_SHUTDOWN)
  if [ "$recovery" == '0x01' ]; then
    log 'System was previously shut down because of low-voltage.'
  fi
  # print out firmware ID
  firmwareID=$(i2c_read ${I2C_BUS} $I2C_MC_ADDRESS $I2C_ID)
  if [ -n "$firmwareID" ]; then
    log "Firmware ID: $firmwareID ($(get_wittypi_model $firmwareID))"
  else
    log 'Firmware ID: N/A'
  fi
  # print out firmware revision
  firmwareRev=$(i2c_read ${I2C_BUS} $I2C_MC_ADDRESS $I2C_FW_REVISION)
  log "Firmware Revision: $(format_value "$firmwareRev" %s)"
  # print out the MCU reset flags, start count and latest power cut
  if [ $(($firmwareRev)) -ge 8 ]; then
    diagnostics=$(get_mcu_diagnostics) || diagnostics='Can not read the MCU diagnostic registers.'
    log "$diagnostics"
  fi
  # print out current voltages and current
  vout=$(format_value "$(get_output_voltage)" %sV)
  iout=$(format_value "$(get_output_current)" %sA)
  if [ "$(get_power_mode)" == 0 ]; then
    log "Current Vout=$vout, Iout=$iout"
  else
    vin=$(format_value "$(get_input_voltage)" %sV)
    log "Current Vin=$vin, Vout=$vout, Iout=$iout"
  fi

  # warn if the recovery voltage threshold is too close to the low voltage threshold (Witty Pi 4 and Mini;
  # the thresholds may have been set before this check existed, or by other software)
  if [ -n "$firmwareID" ] && [ $(($firmwareID)) -ne 55 ]; then
    low=$(i2c_read ${I2C_BUS} $I2C_MC_ADDRESS $I2C_CONF_LOW_VOLTAGE)
    rec=$(i2c_read ${I2C_BUS} $I2C_MC_ADDRESS $I2C_CONF_RECOVERY_VOLTAGE)
    if [ -n "$low" ] && [ -n "$rec" ] && ! voltage_thresholds_ok $(($low)) $(($rec)); then
      log "$(printf 'Warning: recovery voltage threshold %.1fV is less than %.1fV above low voltage threshold %.1fV, the voltage drop under load may turn the Raspberry Pi on and off repeatedly.' $(calc $(($rec))/10) $(calc $MIN_RECOVERY_GAP/10) $(calc $(($low))/10))"
    fi
  fi

  # if temperature sensor thresholds are not set, set them now
  btp=$(i2c_read ${I2C_BUS} $I2C_MC_ADDRESS $I2C_CONF_BELOW_TEMP_POINT)
  otp=$(i2c_read ${I2C_BUS} $I2C_MC_ADDRESS $I2C_CONF_OVER_TEMP_POINT)
  if [ "$btp" == '0x00' ] && [ "$otp" == '0x00' ]; then
    i2cset -y 0x01 $I2C_MC_ADDRESS $I2C_LM75B_THYST 0x004b w
    i2cset -y 0x01 $I2C_MC_ADDRESS $I2C_LM75B_TOS 0x0050 w
  fi
fi

# clear alarm flags (the startup reason below tells whether the startup was scheduled)
if [ $has_mc == 1 ] ; then
  clear_alarm_flags

  reason=$(i2c_read ${I2C_BUS} $I2C_MC_ADDRESS $I2C_ACTION_REASON)
  if [ "$reason" == $REASON_ALARM1 ]; then
    log 'System starts up because scheduled startup is due.'
  elif [ "$reason" == $REASON_CLICK ]; then
    log 'System starts up because the button is clicked.'
  elif [ "$reason" == $REASON_VOLTAGE_RESTORE ]; then
    log 'System starts up because the input voltage reaches the restore voltage.'
  elif [ "$reason" == $REASON_OVER_TEMPERATURE ]; then
    log 'System starts up because temperature is higher than preset value.'
    log "$(get_temperature)"
  elif [ "$reason" == $REASON_BELOW_TEMPERATURE ]; then
    log 'System starts up because temperature is lower than preset value.'
    log "$(get_temperature)"
  elif [ "$reason" == $REASON_ALARM1_DELAYED ]; then
    log 'System starts up because of the scheduled startup got delayed.'
    log 'Maybe the scheduled startup was due when Pi was running, or Pi had been shut down but TXD stayed HIGH to prevent the power cut.'
  elif [ "$reason" == $REASON_USB_5V_CONNECTED ]; then
    log 'System starts up because USB 5V is connected.'
  elif [ "$reason" == $REASON_POWER_CONNECTED ]; then
    log 'System starts up because power supply is newly connected.'
  elif [ "$reason" == $REASON_REBOOT ]; then
    log 'System starts up because it previously reboot.'
  elif [ "$reason" == $REASON_GUARANTEED_WAKE ]; then
    log 'System starts up because guaranteed wake is triggered.'
  else
    log "Unknown/incorrect startup reason: $(format_value "$reason" %s)"
  fi

else
  log 'Witty Pi is not connected, skip I2C communications...'
  TIME_UNKNOWN=2
fi

# L3V7 only: make sure CHRG_PIN and STDBY_PIN are input with internal pull-up
if [ $(($firmwareID)) -eq 55 ]; then
  gpio -g mode $CHRG_PIN up
  gpio -g mode $CHRG_PIN in
  gpio -g mode $STDBY_PIN up
  gpio -g mode $STDBY_PIN in
fi

# delay until GPIO pin state gets stable
counter=0
while [ $counter -lt 5 ]; do  # increase this value if it needs more time
  if [ $(gpio -g read $HALT_PIN) == '1' ] ; then
    counter=$(($counter+1))
  else
    counter=0
  fi
  sleep 1
done

# run beforeScript.sh
prepare_log_file "$cur_dir/wittyPi.log"
"$cur_dir/beforeScript.sh" >> "$cur_dir/wittyPi.log" 2>&1

# run schedule script
if [ $has_mc == 1 ] ; then
  prepare_log_file "$cur_dir/schedule.log"
  "$cur_dir/runScript.sh" 0 revise >> "$cur_dir/schedule.log" &
else
  log 'Witty Pi is not connected, skip schedule script...'
fi

# run afterStartup.sh
prepare_log_file "$cur_dir/wittyPi.log"
"$cur_dir/afterStartup.sh" >> "$cur_dir/wittyPi.log" 2>&1

# indicates system is up
log "Send out the SYS_UP signal via GPIO-$SYSUP_PIN pin."
gpio -g mode $SYSUP_PIN out
gpio -g write $SYSUP_PIN 1
sleep 0.1
gpio -g write $SYSUP_PIN 0
sleep 0.1
gpio -g write $SYSUP_PIN 1
sleep 0.1
gpio -g write $SYSUP_PIN 0
sleep 0.1
gpio -g mode $SYSUP_PIN in

# wait for GPIO-4 (BCM naming) falling, or alarm 2 (shutdown)
log 'Pending for incoming shutdown command...'
gpio -g wfi $HALT_PIN falling

if [ $has_mc == 1 ] ; then
  reason=$(i2c_read ${I2C_BUS} $I2C_MC_ADDRESS $I2C_ACTION_REASON)
  if [ "$reason" == $REASON_ALARM2 ]; then
    log 'Shutting down system because scheduled shutdown is due.'
  elif [ "$reason" == $REASON_CLICK ]; then
    log "Shutting down system because button is clicked or GPIO-$HALT_PIN is pulled down."
  elif [ "$reason" == $REASON_LOW_VOLTAGE ]; then
    vin=$(get_input_voltage)
    vlow=$(get_low_voltage_threshold)
    log "Shutting down system because input voltage is too low: Vin=$(format_value "$vin" %sV), Vlow=$(format_value "$vlow" %s)"
  elif [ "$reason" == $REASON_OVER_TEMPERATURE ]; then
    log 'Shutting down system because over temperature.'
    log "$(get_temperature)"
  elif [ "$reason" == $REASON_BELOW_TEMPERATURE ]; then
    log 'Shutting down system because below temperature.'
    log "$(get_temperature)"
  else
    log "Unknown/incorrect shutdown reason: $(format_value "$reason" %s)"
  fi
else
  log 'Witty Pi is not connected, skip I2C communications...'
fi

# run beforeShutdown.sh
prepare_log_file "$cur_dir/wittyPi.log"
"$cur_dir/beforeShutdown.sh" >> "$cur_dir/wittyPi.log" 2>&1

# shutdown Raspberry Pi
do_shutdown $HALT_PIN $has_mc
