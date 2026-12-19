#!/bin/bash
# Monitor settings, opened from the waybar monitor icon: per screen the resolution,
# scale, position, mirroring the laptop, turning it off, and turning the laptop
# panel off while it is connected. Changes apply right away; the ones that can
# leave a screen black (resolution, mirroring, turning a screen off) are undone
# after 15 s unless kept.
#
# Settings are remembered per screen model, not per port, in
# ~/.local/state/hypr/monitors.json. This script writes the matching hl.monitor()
# rules to monitors.lua next to it, which hypr/monitors.lua loads.
#
# Usage: monitors.sh [status|apply [name]]
#   no argument: wofi menu
#   status:      JSON for the waybar module
#   apply:       re-apply the saved settings (login, hotplug, config reload); with a
#                monitor name, also that monitor's rule (and never leave it mirrored
#                unless that was chosen here)

state_dir="${XDG_STATE_HOME:-$HOME/.local/state}/hypr"
json="$state_dir/monitors.json"
lua="$state_dir/monitors.lua"
mkdir -p "$state_dir"
[ -s "$json" ] || echo '{}' > "$json"

icon_laptop=$'\U000F0322'
icon_monitor=$'\U000F0379'

# hl.monitor() call for one saved entry
to_lua='"hl.monitor({ output = \(.output | tojson), "
    + (if .disabled then "disabled = true"
       else "mode = \(.mode | tojson), position = \(.position | tojson), scale = \(.scale)"
            + (if .mirror then ", mirror = \(.mirror | tojson)" else "" end)
       end)
    + " })"'

monitors() { hyprctl monitors all -j; }
is_laptop() { [[ $1 == eDP* ]]; }
mon() { monitors | jq -c --arg n "$1" '.[] | select(.name == $n)'; }

# Saved settings are keyed by the screen's description (make, model, serial)
key_of() { mon "$1" | jq -r 'if .description != "" then .description else .name end'; }

# The laptop keeps its name (its rule in hypr/monitors.lua uses it); other screens
# are matched by description, so they keep their settings on any port
output_of() {
    local desc
    desc=$(mon "$1" | jq -r .description)
    if is_laptop "$1" || [ -z "$desc" ]; then echo "$1"; else echo "desc:$desc"; fi
}

# Same defaults as hypr/monitors.lua
default_entry() {
    if is_laptop "$1"; then
        jq -nc --arg o "$1" '{output: $o, mode: "highrr", position: "0x0", scale: 1}'
    else
        jq -nc --arg o "$(output_of "$1")" '{output: $o, mode: "preferred", position: "auto-right", scale: 1}'
    fi
}

saved() { jq -c --arg k "$(key_of "$1")" '.[$k] // empty' "$json"; }
entry() { local e; e=$(saved "$1"); [ -n "$e" ] && echo "$e" || default_entry "$1"; }
field() { entry "$1" | jq -r --arg f "$2" '.[$f] // empty'; }

write_lua() {
    {
        echo "-- Written by hypr/scripts/monitors.sh from monitors.json: change it from the menu"
        jq -r "to_entries[] | .value | $to_lua" "$json"
    } > "$lua"
}

save_json() { # jq filter, args...
    local filter=$1 tmp
    shift
    tmp=$(mktemp "$json.XXXXXX")
    jq "$@" "$filter" "$json" > "$tmp" && mv "$tmp" "$json"
    write_lua
}

# Set one field of a monitor's entry; false/null removes it
set_field() { # name field json-value
    save_json '.[$k] = ((.[$k] // $e) + {($f): $v})
        | if $v == false or $v == null then .[$k] |= del(.[$f]) else . end' \
        --arg k "$(key_of "$1")" --argjson e "$(default_entry "$1")" --arg f "$2" --argjson v "$3"
}

apply_monitor() { hyprctl eval "$(entry "$1" | jq -r "$to_lua")" >/dev/null; }

# Laptop panel off while a connected, enabled screen asks for it; back on otherwise
fix_laptop() {
    local mons laptop want cur
    mons=$(monitors)
    laptop=$(jq -r '[.[] | select(.name | startswith("eDP"))][0].name // empty' <<<"$mons")
    [ -z "$laptop" ] && return
    want=$(jq -r --slurpfile s "$json" '[.[] | select((.name | startswith("eDP") | not) and (.disabled | not))
        | (if .description != "" then .description else .name end) as $k
        | $s[0][$k].laptop_off // false] | any' <<<"$mons")
    cur=$(jq -r --arg l "$laptop" '.[] | select(.name == $l) | .disabled' <<<"$mons")
    if [ "$want" = true ] && [ "$cur" = false ]; then
        hyprctl eval "hl.monitor({ output = \"$laptop\", disabled = true })" >/dev/null
    elif [ "$want" = false ] && [ "$cur" = true ]; then
        apply_monitor "$laptop"
    fi
}

enabled_count() { monitors | jq '[.[] | select(.disabled | not)] | length'; }

refresh_waybar() { pkill -RTMIN+11 waybar; }

pick() { # prompt [width] [height]
    wofi --dmenu --cache-file /dev/null --prompt "$1" \
        --style "$HOME/.cache/wal/wofi.css" --width "${2:-460}" --height "${3:-320}"
}

# Ask to keep a change; nothing picked within 15 s (e.g. the screen went black) undoes it
confirm_or_undo() { # name snapshot
    local choice
    choice=$(printf 'Keep\nUndo\n' | timeout 15 \
        wofi --dmenu --cache-file /dev/null --prompt "Keep these settings? Undoing in 15 s" \
        --style "$HOME/.cache/wal/wofi.css" --width 360 --height 140)
    if [ "$choice" = Keep ]; then
        rm -f "$2"
        return
    fi
    mv "$2" "$json"
    write_lua
    apply_monitor "$1"
    fix_laptop
    notify-send -t 2000 "Monitors" "Change undone"
}

snapshot() { local s; s=$(mktemp "$json.undo.XXXXXX"); cp "$json" "$s"; echo "$s"; }

mode_menu() { # name
    local m cur saved_mode menu picked line
    m=$(mon "$1")
    saved_mode=$(field "$1" mode)
    cur=$(jq -r '"\(.width)x\(.height)@\(.refreshRate * 100 | round / 100)"' <<<"$m")
    menu="automatic (the screen's preferred mode)"
    [ "$saved_mode" = preferred ] || [ "$saved_mode" = highrr ] && menu+="  •"
    menu+=$'\n'
    while read -r line; do
        [ "$line" = "$saved_mode" ] && line+="  •"
        menu+="$line"$'\n'
    done < <(jq -r '.availableModes[] | sub("Hz$"; "")' <<<"$m")
    picked=$(printf '%s' "$menu" | pick "Resolution ($cur)" 460 420)
    [ -z "$picked" ] && return
    picked=${picked%%  •}
    case $picked in
    automatic*) is_laptop "$1" && echo highrr || echo preferred ;;
    *) echo "$picked" ;;
    esac
}

monitor_menu() { # name
    local name=$1 m laptop desc label menu picked e snap mirror laptop_off disabled pos v
    laptop=$(monitors | jq -r '[.[] | select(.name | startswith("eDP"))][0].name // empty')
    while true; do
        m=$(mon "$name")
        [ -z "$m" ] && return  # unplugged meanwhile
        e=$(entry "$name")
        desc=$(jq -r '"\(.make) \(.model)"' <<<"$m")
        disabled=$(jq -r .disabled <<<"$m")
        mirror=$(jq -r '.mirror // empty' <<<"$e")
        laptop_off=$(jq -r '.laptop_off // false' <<<"$e")
        pos=$(jq -r .position <<<"$e")
        case $pos in
        auto-left) pos="left of the others" ;; auto-up) pos="above the others" ;;
        auto-down) pos="below the others" ;; 0x0) pos="top left" ;; *) pos="right of the others" ;;
        esac

        menu=""
        if [ "$disabled" = true ]; then
            menu+="Turn on"$'\n'
        else
            label=$(jq -r '"\(.width)x\(.height) @ \(.refreshRate | round)Hz"' <<<"$m")
            [ "$(jq -r .mode <<<"$e")" = preferred ] || [ "$(jq -r .mode <<<"$e")" = highrr ] && label+="  (automatic)"
            menu+="Resolution: $label"$'\n'
            menu+="Scale: $(jq -r .scale <<<"$m")"$'\n'
            if ! is_laptop "$name"; then
                if [ -n "$mirror" ]; then
                    menu+="Mirror the laptop: on"$'\n'
                else
                    menu+="Position: $pos"$'\n'
                    [ -n "$laptop" ] && menu+="Mirror the laptop: off"$'\n'
                fi
                [ -n "$laptop" ] && menu+="Laptop screen off while connected: $([ "$laptop_off" = true ] && echo on || echo off)"$'\n'
                menu+="Turn off"$'\n'
            fi
        fi
        [ -n "$(saved "$name")" ] && menu+="Reset to automatic"$'\n'

        picked=$(printf '%s' "$menu" | pick "$name · $desc")
        [ -z "$picked" ] && return

        case $picked in
        Resolution*)
            v=$(mode_menu "$name")
            [ -z "$v" ] && continue
            snap=$(snapshot)
            set_field "$name" mode "$(jq -n --arg v "$v" '$v')"
            apply_monitor "$name"
            confirm_or_undo "$name" "$snap"
            ;;
        Scale*)
            v=$(printf '1\n1.25\n1.5\n2\n' | pick "Scale" 300 240)
            [ -z "$v" ] && continue
            set_field "$name" scale "$v"
            apply_monitor "$name"
            ;;
        Position*)
            v=$(printf 'right of the others\nleft of the others\nabove the others\nbelow the others\n' \
                | pick "Position" 340 240)
            case $v in
            right*) v=auto-right ;; left*) v=auto-left ;; above*) v=auto-up ;; below*) v=auto-down ;;
            *) continue ;;
            esac
            set_field "$name" position "\"$v\""
            apply_monitor "$name"
            ;;
        "Mirror the laptop: off")
            snap=$(snapshot)
            set_field "$name" laptop_off false
            set_field "$name" mirror "\"$laptop\""
            apply_monitor "$name"
            fix_laptop
            confirm_or_undo "$name" "$snap"
            ;;
        "Mirror the laptop: on")
            set_field "$name" mirror null
            apply_monitor "$name"
            ;;
        "Laptop screen off while connected: off")
            snap=$(snapshot)
            set_field "$name" mirror null
            set_field "$name" laptop_off true
            apply_monitor "$name"
            fix_laptop
            confirm_or_undo "$name" "$snap"
            ;;
        "Laptop screen off while connected: on")
            set_field "$name" laptop_off false
            fix_laptop
            ;;
        "Turn off")
            if [ "$(enabled_count)" -le 1 ]; then
                notify-send -t 3000 "Monitors" "It's the only screen on, so it stays on"
                continue
            fi
            snap=$(snapshot)
            set_field "$name" disabled true
            apply_monitor "$name"
            fix_laptop
            confirm_or_undo "$name" "$snap"
            ;;
        "Turn on")
            set_field "$name" disabled false
            apply_monitor "$name"
            fix_laptop
            ;;
        "Reset to automatic")
            save_json 'del(.[$k])' --arg k "$(key_of "$name")"
            apply_monitor "$name"
            fix_laptop
            ;;
        esac
        refresh_waybar
    done
}

case $1 in
status)
    monitors | jq -c --arg i "$icon_monitor" '{
        text: $i,
        tooltip: ([.[] | "\(.name)  \(.model)  "
            + (if .disabled then "off" else "\(.width)x\(.height) @ \(.refreshRate | round)Hz, scale \(.scale)" end)]
            | join("\n")) + "\nClick: monitor settings"
    }'
    ;;
apply)
    write_lua
    if [ -n "$2" ] && [ -n "$(mon "$2")" ]; then
        # never leave a new screen mirrored unless mirroring was chosen in the menu
        if [ -n "$(saved "$2")" ] || [ "$(mon "$2" | jq -r .mirrorOf)" != none ]; then
            apply_monitor "$2"
        fi
    fi
    fix_laptop
    ;;
*)
    menu=""
    while IFS=$'\t' read -r name model state; do
        is_laptop "$name" && menu+="$icon_laptop" || menu+="$icon_monitor"
        menu+="  $name  $model  $state"$'\n'
    done < <(monitors | jq -r '.[] | [.name, .model,
        (if .disabled then "off" else "\(.width)x\(.height)@\(.refreshRate | round)Hz" end)] | @tsv')
    picked=$(printf '%s' "$menu" | pick "Monitors" 460 200)
    [ -z "$picked" ] && exit 0
    monitor_menu "$(awk '{print $2}' <<<"$picked")"
    ;;
esac
