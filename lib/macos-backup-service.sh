#!/bin/bash
# launchd only wakes the installed application. The desktop scheduler owns
# profile selection, locking, validation, backup history and retry deadlines.
set -eu
action=${1:?expected install, remove or wake}
if [ "${AGENTS_NO_SCHEDULE_LOAD:-}" = 1 ] || [ -n "${AGENT_SYNC_DESKTOP_STATE_DIR:-}" ]; then
  exit 0
fi
bundle=${2:?expected application bundle}
schedule=${3:?expected schedule file}
bundle_id=$(/usr/bin/plutil -extract CFBundleIdentifier raw "$bundle/Contents/Info.plist")
label="$bundle_id.backup"
domain="gui/$(id -u)"
plist_dir="$HOME/Library/LaunchAgents"
plist="$plist_dir/$label.plist"

if [ "$action" = wake ]; then
  [ -f "$schedule" ] || exit 0
  enabled=$(/usr/bin/plutil -extract enabled raw "$schedule") || exit 1
  [ "$enabled" = true ] || exit 0
  due=$(/usr/bin/plutil -extract nextRunAt raw "$schedule") || exit 0
  case "$due" in ????-??-??T??:??:??*Z) ;; *) exit 0 ;; esac
  now=$(/bin/date -u '+%Y-%m-%dT%H:%M:%S')
  # Let Dart re-evaluate an upcoming deadline if the system time zone changed.
  offset=$(/usr/bin/plutil -extract calendarOffsetMinutes raw "$schedule" 2>/dev/null || true)
  deadline=$(/bin/date -j -u -f '%Y-%m-%dT%H:%M:%S' "${due:0:19}" '+%s') || exit 0
  zone=$(/bin/date -r "$deadline" '+%z')
  case "$zone" in
    +????|-????)
      minutes=$((10#${zone:1:2} * 60 + 10#${zone:3:2}))
      [ "${zone:0:1}" != - ] || minutes=$((-minutes))
      if [ "$offset" = "$minutes" ] && [[ "${due:0:19}" > "$now" ]]; then exit 0; fi ;;
  esac
  # A development or isolated test copy may share the bundle identifier.
  running=$(/usr/bin/lsappinfo find "bundlepath=$bundle" || true)
  case "$running" in *ASN:*) exit 0 ;; esac
  exec /usr/bin/open -gnj "$bundle" --env "HOME=$HOME" --args --hidden
fi

loaded() { /bin/launchctl print "$domain/$label" >/dev/null 2>&1; }
unload() { if loaded; then /bin/launchctl bootout "$domain/$label"; fi; }
if [ "$action" = remove ]; then
  unload
  rm -f "$plist"
  exit 0
fi
[ "$action" = install ] || exit 2
frequency=${4:?expected frequency}
time=${5:?expected local time}
weekday=${6:?expected weekday}
mkdir -p "$plist_dir"
stage=$(mktemp -d "$plist_dir/.$label.XXXXXX")
trap 'rm -rf "$stage"' EXIT
job="$stage/job.plist"
# plutil escapes bundle and state paths as property-list strings.
pl=/usr/bin/plutil
"$pl" -create xml1 "$job"
"$pl" -insert Label -string "$label" "$job"
"$pl" -insert ProgramArguments -array "$job"
args=(/bin/bash "$bundle/Contents/Resources/agent-sync/lib/macos-backup-service.sh" wake "$bundle" "$schedule")
for i in "${!args[@]}"; do
  "$pl" -insert "ProgramArguments.$i" -string "${args[$i]}" "$job"
done
"$pl" -insert EnvironmentVariables -dictionary "$job"
"$pl" -insert EnvironmentVariables.HOME -string "$HOME" "$job"
"$pl" -insert RunAtLoad -bool YES "$job"
if [ "$frequency" != customCron ]; then
  "$pl" -insert StartCalendarInterval -dictionary "$job"
fi
interval=900
case "$frequency" in
  weekly|daily)
    "$pl" -insert StartCalendarInterval.Hour -integer "$((10#${time%:*}))" "$job"
    "$pl" -insert StartCalendarInterval.Minute -integer "$((10#${time#*:}))" "$job"
    if [ "$frequency" = weekly ]; then
      "$pl" -insert StartCalendarInterval.Weekday -integer "$((weekday % 7))" "$job"
    fi ;;
  hourly) "$pl" -insert StartCalendarInterval.Minute -integer 0 "$job" ;;
  customCron) interval=60 ;; # The persisted deadline handles cron expressions.
  *) exit 2 ;;
esac
"$pl" -insert StartInterval -integer "$interval" "$job"
if [ -f "$plist" ] && cmp -s "$job" "$plist" && loaded; then
  exit 0
fi
[ ! -f "$plist" ] || cp -p "$plist" "$stage/previous"
unload
mv "$job" "$plist"
if ! /bin/launchctl bootstrap "$domain" "$plist"; then
  rm -f "$plist"
  if [ -f "$stage/previous" ]; then
    mv "$stage/previous" "$plist"
    /bin/launchctl bootstrap "$domain" "$plist"
  fi
  exit 1
fi
