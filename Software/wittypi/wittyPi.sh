[ -z $BASH ] && { exec bash "$0" "$@" || exit; }
#!/bin/bash
# file: wittyPi.sh
#
# Run this application to interactly configure your Witty Pi
#

# include utilities scripts in same directory
my_dir="`dirname \"$0\"`"
my_dir="`( cd \"$my_dir\" && pwd )`"
if [ -z "$my_dir" ] ; then
  exit 1
fi
. $my_dir/utilities.sh

echo '================================================================================'
echo '|                                                                              |'
echo '|   Witty Pi - Realtime Clock + Power Management for Raspberry Pi              |'
echo '|                                                                              |'
echo "|            < Version ${SOFTWARE_VERSION} >     by Dun Cat B.V. (UUGear)                     |"
echo '|                                                                              |'
echo '================================================================================'

if [ $(is_mc_connected) -ne 1 ]; then
  echo ''
  log 'Seems Witty Pi board is not connected? Quitting...'
  echo ''
  exit
fi

if one_wire_confliction ; then
	echo ''
	log 'Confliction detected:'
	log "1-Wire interface is enabled on GPIO-$HALT_PIN, which is also used by Witty Pi."
	log 'You may solve this confliction by moving 1-Wire interface to another GPIO pin.'
	echo ''
	exit
fi

# do not run further if wiringPi is not installed
if ! hash gpio 2>/dev/null; then
  echo ''
  log 'Seems wiringPi is not installed, please run again the latest installation script to fix this.'
  echo ''
  exit
fi

if [ $(is_mc_connected) -eq 1 ]; then
  firmwareID=$(i2c_read ${I2C_BUS} $I2C_MC_ADDRESS $I2C_ID)
  firmwareRev=$(i2c_read ${I2C_BUS} $I2C_MC_ADDRESS $I2C_FW_REVISION)
fi

# interactive actions
# checks of the menu input: values are given to awk with -v, so a leading zero does not make an octal number
# argument: input; returns 0 if it is a decimal number, e.g. 3, -1.5, .5
is_number()
{
  [[ "$1" =~ ^[+-]?([0-9]+\.?[0-9]*|\.[0-9]+)$ ]]
}

# argument: input; returns 0 if it is an integer, e.g. 7, -30, 010
is_integer()
{
  [[ "$1" =~ ^[+-]?[0-9]+$ ]]
}

# arguments: number, min, max; returns 0 if min <= number <= max
in_range()
{
  (( $(awk -v x="$1" -v a="$2" -v b="$3" 'BEGIN { print (x + 0 >= a + 0 && x + 0 <= b + 0) }') ))
}

# arguments: number, scale; prints number * scale rounded to an integer, e.g. "scaled 11.55 10" prints 116
scaled()
{
  awk -v x="$1" -v s="$2" 'BEGIN { v = x * s; v = (v < 0) ? int(v - 0.5) : int(v + 0.5); print v + 0 }'
}

# argument: value in tenths (e.g. of volts or seconds); prints it with one decimal, e.g. 116 -> 11.6
tenths()
{
  awk -v v="$1" 'BEGIN { printf "%.1f", v / 10 }'
}

# arguments: register, value, message; writes the register and logs the message, or reports the failure
write_setting()
{
  if i2c_write ${I2C_BUS} $I2C_MC_ADDRESS $1 $2; then
    log "$3"
  else
    echo '  Failed to change the setting.'
  fi
  sleep 2
}

synchronize_with_network_time()
{
  if $(has_internet) ; then
    log '  Internet detected, apply network time to system and Witty Pi...'
    # do not write the system time to RTC if it was not set to the network time
    net_to_system && system_to_rtc
  else
    log '  Internet not accessible, skip time synchronization.'
  fi
}

schedule_startup()
{
  local startup_time
  if ! startup_time=$(get_startup_time); then
    echo '  Can not read the auto startup time.'
  elif [ "$startup_time" == '00 00:00:00' ]; then
    echo '  Auto startup time is not set yet.'
  else
    echo "  Auto startup time is currently set to \"$startup_time\""
  fi
  if [ -f "$my_dir/schedule.wpi" ]; then
      echo '  [WARNING] Your manual scheduling may disturb the running schedule script!'
  fi
  read -p '  When do you want your Raspberry Pi to auto startup? (dd HH:MM:SS) ' when
  if [[ $when =~ ^[0-3][0-9][[:space:]][0-2][0-9]:[0-5][0-9]:[0-5][0-9]$ ]]; then
    IFS=' ' read -r date timestr <<< "$when"
    IFS=':' read -r hour minute second <<< "$timestr"
    if [ $((10#$date>31)) == '1' ] || [ $((10#$date<1)) == '1' ]; then
      echo '  Day value should be 01~31.'
    elif [ $((10#$hour>23)) == '1' ]; then
      echo '  Hour value should be 00~23.'
    else
      local res=$(check_sys_and_rtc_time)
      if [ -z "$res" ]; then
        log "  Setting startup time to \"$when\""
        if set_startup_time $date $hour $minute $second; then
          log '  Done :-)'
        else
          log '  Failed to set the startup time.'
        fi
      else
        log "$res"
      fi
    fi
  else
    echo "  Sorry I don't recognize your input :-("
  fi
}

schedule_shutdown()
{
  local shutdown_time
  if ! shutdown_time=$(get_shutdown_time); then
    echo '  Can not read the auto shutdown time.'
  elif [ "$shutdown_time" == '00 00:00:00' ]; then
    echo '  Auto shutdown time is not set yet.'
  else
    echo -e "  Auto shutdown time is currently set to \"$shutdown_time\""
  fi
  if [ -f "$my_dir/schedule.wpi" ]; then
      echo '  [WARNING] Your manual scheduling may disturb the running schedule script!'
  fi
  read -p '  When do you want your Raspberry Pi to auto shutdown? (dd HH:MM:SS) ' when
  if [[ $when =~ ^[0-3][0-9][[:space:]][0-2][0-9]:[0-5][0-9]:[0-5][0-9]$ ]]; then
    IFS=' ' read -r date timestr <<< "$when"
    IFS=':' read -r hour minute second <<< "$timestr"
    if [ $((10#$date>31)) == '1' ] || [ $((10#$date<1)) == '1' ]; then
      echo '  Day value should be 01~31.'
    elif [ $((10#$hour>23)) == '1' ]; then
      echo '  Hour value should be 00~23.'
    else
      local res=$(check_sys_and_rtc_time)
      if [ -z "$res" ]; then
        log "  Setting shutdown time to \"$when\""
        if set_shutdown_time $date $hour $minute $second; then
          log '  Done :-)'
        else
          log '  Failed to set the shutdown time.'
        fi
      else
        log "$res"
      fi
    fi
  else
    echo "  Sorry I don't recognize your input :-("
  fi
}

choose_schedule_script()
{
  local res=$(check_sys_and_rtc_time)
  if [ -z "$res" ]; then
    local files=($my_dir/schedules/*.wpi)
    local count=${#files[@]}
    echo "  I can see $count schedule scripts in the \"schedules\" directory:"
    for (( i=0; i<$count; i++ ));
    do
      echo "  [$(($i+1))] ${files[$i]##*/}"
    done
    read -p "  Which schedule script do you want to use? (1~$count) " index
    if is_integer "$index" && in_range "$index" 1 $count; then
      index=$(scaled "$index" 1)
      local script=${files[$((index-1))]};
      log "  Copying \"${script##*/}\" to \"schedule.wpi\"..."
      cp ${script} "$my_dir/schedule.wpi"
      log '  Running the script...'
      prepare_log_file "$my_dir/schedule.log"
      . "$my_dir/runScript.sh" | tee -a "$my_dir/schedule.log"
      log '  Done :-)'
    else
      echo "  \"$index\" is not a good choice, I need a number from 1 to $count"
    fi
  else
    log "$res"
  fi
}

configure_low_voltage_threshold()
{
  local min=2.0 max=25.0
  if [ $(($firmwareID)) -eq 55 ]; then
    min=3.0
    max=4.2
  fi
  read -p "Input low voltage ($min~$max, value in volts, 0=Disabled): " threshold
  if is_number "$threshold" && in_range "$threshold" $min $max; then
    local t=$(scaled "$threshold" 10)
    local rec
    if [ $(($firmwareID)) -eq 55 ]; then
      rec=255   # L3V7: register 22 is the USB 5V auto-on setting, not a voltage
    elif ! rec=$(i2c_read ${I2C_BUS} $I2C_MC_ADDRESS $I2C_CONF_RECOVERY_VOLTAGE); then
      echo '  Can not read the recovery voltage threshold, nothing is changed.' && sleep 2
      return
    fi
    if ! voltage_thresholds_ok $t $(($rec)); then
      printf '  The low voltage threshold must be at least %.1fV below the recovery voltage threshold (%.1fV).\n' $(calc $MIN_RECOVERY_GAP/10) $(calc $(($rec))/10)
      sleep 2
    else
      write_setting $I2C_CONF_LOW_VOLTAGE $t "  Low voltage threshold set to $(tenths $t)V!"
    fi
  elif is_number "$threshold" && in_range "$threshold" 0 0; then
    write_setting $I2C_CONF_LOW_VOLTAGE 255 'Disabled low voltage threshold!'
  else
    echo "Please input from $min to $max ..." && sleep 2
  fi
}

configure_recovery_voltage_threshold()
{
  if [ $(($firmwareID)) -eq 55 ]; then
    # Witty Pi 4 L3V7
    read -p 'Turn on RPi when USB 5V is connected (0=No, 1=Yes): ' action
    if [ "$action" == '0' ]; then
      write_setting $I2C_CONF_RECOVERY_VOLTAGE 0 '  Will do nothing when USB 5V is connected.'
    elif [ "$action" == '1' ]; then
      write_setting $I2C_CONF_RECOVERY_VOLTAGE 1 '  Will turn on RPi when USB 5V is connected.'
    else
      echo 'Please input 0 or 1'
    fi
  else
    # Witty Pi 4 and Mini
    read -p 'Input recovery voltage (2.0~25.0, value in volts, 0=Disabled): ' threshold
    if is_number "$threshold" && in_range "$threshold" 2.0 25.0; then
      local t=$(scaled "$threshold" 10)
      local low
      if ! low=$(i2c_read ${I2C_BUS} $I2C_MC_ADDRESS $I2C_CONF_LOW_VOLTAGE); then
        echo '  Can not read the low voltage threshold, nothing is changed.' && sleep 2
      elif ! voltage_thresholds_ok $(($low)) $t; then
        printf '  The recovery voltage threshold must be at least %.1fV above the low voltage threshold (%.1fV).\n' $(calc $MIN_RECOVERY_GAP/10) $(calc $(($low))/10)
        sleep 2
      else
        write_setting $I2C_CONF_RECOVERY_VOLTAGE $t "  Recovery voltage threshold set to $(tenths $t)V!"
      fi
    elif is_number "$threshold" && in_range "$threshold" 0 0; then
      write_setting $I2C_CONF_RECOVERY_VOLTAGE 255 'Disabled recovery voltage threshold!'
    else
      echo 'Please input from 2.0 to 25.0 ...' && sleep 2
    fi
  fi
}

configure_over_temperature_action()
{
  read -p 'Choose action for over temperature (0=None, 1=Shutdown, 2=Startup): ' oa
  if [ "$oa" == '0' ]; then
    clear_over_temperature_action
    sleep 2
  elif [ "$oa" == '1' ] || [ "$oa" == '2' ]; then
    read -p 'Input over temperature point (-30~80, value in Celsius degree): ' ot
    if is_integer "$ot" && in_range "$ot" -30 80; then
      ot=$(scaled "$ot" 1)
      if set_over_temperature_action $oa $ot; then
        local action=$(over_temperature_action $oa $ot)
        log "  Over temperature action is set: $action"
      else
        echo '  Failed to change the setting.'
      fi
      sleep 2
    else
      echo 'Please input integer between -30 and 80...'
    fi
  else
    echo 'Please input 0, 1 or 2...' && sleep 2
  fi
}

configure_below_temperature_action()
{
  read -p 'Choose action for below temperature (0=None, 1=Shutdown, 2=Startup): ' ba
  if [ "$ba" == '0' ]; then
    clear_below_temperature_action
    sleep 2
  elif [ "$ba" == '1' ] || [ "$ba" == '2' ]; then
    read -p 'Input below temperature point (-30~80, value in Celsius degree): ' bt
    if is_integer "$bt" && in_range "$bt" -30 80; then
      bt=$(scaled "$bt" 1)
      if set_below_temperature_action $ba $bt; then
        local action=$(below_temperature_action $ba $bt)
        log "  Below temperature action is set: $action"
      else
        echo '  Failed to change the setting.'
      fi
      sleep 2
    else
      echo 'Please input integer between -30 and 80...'
    fi
  else
    echo 'Please input 0, 1 or 2...' && sleep 2
  fi
}

set_default_state()
{
  read -p 'Input new default state (1 or 0: 1=ON, 0=OFF): ' state
  case $state in
    0) write_setting $I2C_CONF_DEFAULT_ON 0 'Set to "Default OFF"!';;
    1) write_setting $I2C_CONF_DEFAULT_ON 1 'Set to "Default ON"!';;
    *) echo 'Please input 1 or 0 ...' && sleep 2;;
  esac
}

set_power_cut_delay()
{
  local maxVal='8.0';
	if [ $(($firmwareID)) -ge 38 ]; then
    maxVal='25.0'
  fi
  read -p "Input new delay (0.0~$maxVal: value in seconds): " delay
  if is_number "$delay" && in_range "$delay" 0 $maxVal; then
    local d=$(scaled "$delay" 10)
    if [ $d -lt 50 ]; then
      echo '  With a delay shorter than 5 seconds, the power may be cut before Raspberry Pi has completely shut down.'
      read -p "  Do you really want to set it to $(tenths $d) seconds? (y/N) " confirm
      if [[ ! "$confirm" =~ ^([Yy]|[Yy][Ee][Ss])$ ]]; then
        echo '  Power cut delay is not changed.' && sleep 2
        return
      fi
    fi
    write_setting $I2C_CONF_POWER_CUT_DELAY $d "Power cut delay set to $(tenths $d) seconds!"
  else
    echo "Please input from 0.0 to $maxVal ..." && sleep 2
  fi
}

set_pulsing_interval()
{
	read -p 'Input new interval (value in seconds, 1~20): ' interval
	if is_integer "$interval" && in_range "$interval" 1 20; then
	  interval=$(scaled "$interval" 1)
	  write_setting $I2C_CONF_PULSE_INTERVAL $interval "Pulsing interval set to $interval seconds!"
	else
	  echo 'Please input from 1 to 20' && sleep 2
	fi
}

set_white_led_duration()
{
	read -p 'Input new duration for white LED (value in milliseconds, 0~254): ' duration
	if is_integer "$duration" && in_range "$duration" 0 254; then
	  duration=$(scaled "$duration" 1)
	  write_setting $I2C_CONF_BLINK_LED $duration "White LED duration set to $duration!"
	else
	  echo 'Please input from 0 to 254' && sleep 2
	fi
}

set_dummy_load_duration()
{
	read -p 'Input new duration for dummy load (value in milliseconds, 0~254): ' duration
	if is_integer "$duration" && in_range "$duration" 0 254; then
	  duration=$(scaled "$duration" 1)
	  write_setting $I2C_CONF_DUMMY_LOAD $duration "Dummy load duration set to $duration!"
	else
	  echo 'Please input from 0 to 254' && sleep 2
	fi
}

# arguments: name (Vin, Vout or Iout), adjustment register, unit (V or A), unit name (volts or amps)
set_adjustment()
{
  local adj
  read -p "Input $1 adjustment (-1.27~1.27: value in $4): " adj
  if is_number "$adj" && in_range "$adj" -1.27 1.27; then
    local reg=$(adjustment_register_value $adj)
    write_setting $2 $reg "$1 adjustment set to $(adjustment_value $reg)$3!"
  else
    echo 'Please input from -1.27 to 1.27 ...' && sleep 2
  fi
}

set_default_on_delay()
{
  if [ $(($firmwareRev)) -ge 2 ]; then
    read -p 'Wait how many seconds before Auto-ON (0~10): ' delay
  	if is_integer "$delay" && in_range "$delay" 0 10; then
  	  delay=$(scaled "$delay" 1)
  	  write_setting $I2C_CONF_DEFAULT_ON_DELAY $delay "Default ON delay set to $delay seconds!"
  	else
  	  echo 'Please input from 0 to 10' && sleep 2
  	fi
  else
    echo 'Please choose from 1 to 8';
  fi
}

other_settings()
{
  echo 'Here you can set:'
  echo -n '  [1] Default state when powered'
  local ds=$(i2c_read ${I2C_BUS} $I2C_MC_ADDRESS $I2C_CONF_DEFAULT_ON)
  if [ -z "$ds" ]; then
    echo ' [N/A]'
  elif [ $(($ds)) -eq 0 ]; then
    echo ' [default OFF]'
	else
    echo ' [default ON]'
  fi
  echo -n '  [2] Power cut delay after shutdown'
  local pcd=$(i2c_read ${I2C_BUS} $I2C_MC_ADDRESS $I2C_CONF_POWER_CUT_DELAY)
  [ -n "$pcd" ] && pcd="$(tenths $(($pcd))) Seconds"
  echo " [$(format_value "$pcd" %s)]"
  echo -n '  [3] Pulsing interval during sleep'
  local pi=$(i2c_read ${I2C_BUS} $I2C_MC_ADDRESS $I2C_CONF_PULSE_INTERVAL)
  [ -n "$pi" ] && pi="$(($pi)) Seconds"
  echo " [$(format_value "$pi" %s)]"
  echo -n '  [4] White LED duration'
  local led=$(i2c_read ${I2C_BUS} $I2C_MC_ADDRESS $I2C_CONF_BLINK_LED)
  echo " [$(format_value "$led" %d)]"
  echo -n '  [5] Dummy load duration'
  local dload=$(i2c_read ${I2C_BUS} $I2C_MC_ADDRESS $I2C_CONF_DUMMY_LOAD)
  echo " [$(format_value "$dload" %d)]"
  echo -n '  [6] Vin adjustment'
  printf ' [%s]\n' "$(format_value "$(get_adjustment $I2C_CONF_ADJ_VIN)" %sV)"
  echo -n '  [7] Vout adjustment'
  printf ' [%s]\n' "$(format_value "$(get_adjustment $I2C_CONF_ADJ_VOUT)" %sV)"
  echo -n '  [8] Iout adjustment'
  printf ' [%s]\n' "$(format_value "$(get_adjustment $I2C_CONF_ADJ_IOUT)" %sA)"
  local optionCount=8;
  if [ $(($firmwareRev)) -ge 2 ]; then
    echo -n '  [9] Default ON delay'
    local dod=$(i2c_read ${I2C_BUS} $I2C_MC_ADDRESS $I2C_CONF_DEFAULT_ON_DELAY)
    [ -n "$dod" ] && dod="$(($dod)) Seconds"
    echo " [$(format_value "$dod" %s)]"
    optionCount=9;
  fi
  read -p "Which parameter to set? (1~$optionCount) " action
  case $action in
      1 ) set_default_state;;
      2 ) set_power_cut_delay;;
      3 ) set_pulsing_interval;;
      4 ) set_white_led_duration;;
      5 ) set_dummy_load_duration;;
      6 ) set_adjustment Vin $I2C_CONF_ADJ_VIN V volts;;
      7 ) set_adjustment Vout $I2C_CONF_ADJ_VOUT V volts;;
      8 ) set_adjustment Iout $I2C_CONF_ADJ_IOUT A amps;;
      9 ) set_default_on_delay;;
      * ) echo "Please choose from 1 to $optionCount";;
  esac
}

reset_startup_time()
{
  log '  Clearing auto startup time...' '-n'
  clear_startup_time
  log ' done :-)'
}

reset_shutdown_time()
{
  log '  Clearing auto shutdown time...' '-n'
  clear_shutdown_time
  log ' done :-)'
}

delete_schedule_script()
{
  log '  Deleting "schedule.wpi" file...' '-n'
  if [ -f "$my_dir/schedule.wpi" ]; then
    rm "$my_dir/schedule.wpi"
    log ' done :-)'
  else
    log ' file does not exist'
  fi
}

reset_low_voltage_threshold()
{
  log '  Clearing low voltage threshold...' '-n'
  clear_low_voltage_threshold
  log ' done :-)'
}

reset_recovery_voltage_threshold()
{
  log '  Clearing recovery voltage threshold...' '-n'
  clear_recovery_voltage_threshold
  log ' done :-)'
}

reset_over_temperature_action()
{
  log '  Clearing over temperature action...' '-n'
  clear_over_temperature_action
  log ' done :-)'
}

reset_below_temperature_action()
{
  log '  Clearing below temperature action...' '-n'
  clear_below_temperature_action
  log ' done :-)'
}

reset_all()
{
  reset_startup_time
  reset_shutdown_time
  delete_schedule_script
  reset_low_voltage_threshold
  reset_recovery_voltage_threshold
  reset_over_temperature_action
  reset_below_temperature_action
}

reset_data()
{
  echo 'Here you can reset some data:'
  echo '  [1] Clear scheduled startup time'
  echo '  [2] Clear scheduled shutdown time'
  echo '  [3] Stop using schedule script'
  echo '  [4] Clear low voltage threshold'
  if [ $(($firmwareID)) -eq 55 ]; then
    echo '  [5] Restore action when USB power is connected'
  else
    echo '  [5] Clear recovery voltage threshold'
  fi
  echo '  [6] Clear over temperature action'
  echo '  [7] Clear below temperature action'
  echo '  [8] Perform all actions above'
  read -p "Which action to perform? (1~8) " action
  case $action in
      1 ) reset_startup_time;;
      2 ) reset_shutdown_time;;
      3 ) delete_schedule_script;;
      4 ) reset_low_voltage_threshold;;
      5 ) reset_recovery_voltage_threshold;;
      6 ) clear_over_temperature_action;;
      7 ) clear_below_temperature_action;;
      8 ) reset_all;;
      * ) echo 'Please choose from 1 to 8';;
  esac
}

# ask user for action
while true; do
  # output the model
  if [ -n "$firmwareID" ]; then
    model=$(get_wittypi_model $firmwareID) || model+=" (firmware ID $firmwareID)"
    echo ">>> Model: $model"
  else
    echo '>>> Model: N/A'
  fi

  # output temperature
  temperature='>>> Current temperature: '
  temperature+="$(get_temperature)"
  echo "$temperature"

  # output system time
  systime='>>> Your system time is: '
  systime+="$(get_sys_time)"
  echo "$systime"

  # output RTC time
  rtctime='>>> Your RTC time is:    '
  rtctime+="$(get_rtc_time)"
  echo "$rtctime"

  # voltages report
  if [ $(is_mc_connected) -eq 1 ]; then
    vin=$(get_input_voltage)
    vout=$(get_output_voltage)
    iout=$(get_output_current)
    voltages=">>> "
    if [ "$(get_power_mode)" != 0 ]; then
		  voltages+="Vin=$(format_value "$vin" %.02fV), "
		fi
    voltages+="Vout=$(format_value "$vout" %.02fV), Iout=$(format_value "$iout" %.02fA)"
    
    if [ $(($firmwareID)) -eq 55 ]; then
      chrg=$(gpio -g read $CHRG_PIN)
      stdby=$(gpio -g read $STDBY_PIN)
      if [ "$chrg" == "1" ] && [ "$stdby" == "1" ]; then
        voltages+=" (discharging battery...)"
      elif [ "$chrg" == "0" ] && [ "$stdby" == "1" ]; then
        voltages+=" (charging battery...)"  
      fi
    fi
    
    echo "$voltages"
  fi

  # let user choose action
  echo 'Now you can:'
  echo '  1. Write system time to RTC'
  echo '  2. Write RTC time to system'
  echo '  3. Synchronize with network time'
  echo -n '  4. Schedule next shutdown'
  if ! shutdown_time=$(get_shutdown_time); then
    echo '  [N/A]'
  elif [ "$shutdown_time" == '00 00:00:00' ]; then
    echo ''
  else
    echo "  [$shutdown_time]";
  fi
  echo -n '  5. Schedule next startup'
  if ! startup_time=$(get_startup_time); then
    echo '  [N/A]'
  elif [ "$startup_time" == '00 00:00:00' ]; then
    echo ''
  else
    echo "  [$startup_time]";
  fi
  echo -n '  6. Choose schedule script'
  if [ -f "$my_dir/schedule.wpi" ]; then
    echo ' [in use]'
  else
    echo ''
  fi
  echo -n '  7. Set low voltage threshold'
  if ! lowVolt=$(get_low_voltage_threshold); then
    echo '  [N/A]'
  elif [ "$lowVolt" == 'disabled' ]; then
    echo ''
  else
    echo "  [$lowVolt]";
  fi
  if [ $(($firmwareID)) -eq 55 ]; then
    echo -n '  8. Auto-On when USB 5V is connected'
    recV=$(i2c_read ${I2C_BUS} $I2C_MC_ADDRESS $I2C_CONF_RECOVERY_VOLTAGE)
    if [ -z "$recV" ]; then
      echo '  [N/A]'
    elif [ $(($recV)) -gt 0 ]; then
      echo "  [Yes]";
    else
      echo "  [No]";
    fi
  else
    echo -n '  8. Set recovery voltage threshold'
    if ! recVolt=$(get_recovery_voltage_threshold); then
      echo '  [N/A]'
    elif [ "$recVolt" == 'disabled' ]; then
      echo ''
    else
      echo "  [$recVolt]";
    fi
  fi
  echo -n '  9. Set over temperature action'
  if ! ota=$(over_temperature_action); then
    echo '  [N/A]'
  elif [ "$ota" != '' ]; then
    echo "  [$ota]"
  else
    echo
  fi
  echo -n ' 10. Set below temperature action'
  if ! bta=$(below_temperature_action); then
    echo '  [N/A]'
  elif [ "$bta" != '' ]; then
    echo "  [$bta]"
  else
    echo
  fi
  echo ' 11. View/change other settings...'
  echo ' 12. Reset data...'
  echo ' 13. Exit'
  read -p 'What do you want to do? (1~13) ' action
  case $action in
      1 ) system_to_rtc;;
      2 ) rtc_to_system;;
      3 ) synchronize_with_network_time;;
      4 ) schedule_shutdown;;
      5 ) schedule_startup;;
      6 ) choose_schedule_script;;
      7 ) configure_low_voltage_threshold;;
      8 ) configure_recovery_voltage_threshold;;
      9 ) configure_over_temperature_action;;
     10 ) configure_below_temperature_action;;
     11 ) other_settings;;
     12 ) reset_data;;
     13 ) exit;;
      * ) echo 'Please choose from 1 to 13';;
  esac
  echo ''
  echo '================================================================================'
done
