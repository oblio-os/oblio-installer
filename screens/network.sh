# SPDX-License-Identifier: GPL-3.0-or-later
#
# Wi-Fi, only when there's no internet, and it can be skipped. Networks joined here go along to the installed system.
# shellcheck shell=bash disable=SC2034,SC2153,SC2154

online() { curl -fsI --max-time 6 "${OBLIO_NET_CHECK:-https://deb.debian.org}" >/dev/null 2>&1; }

# the installer opens within seconds: first lets the network finish starting (a cable can take a while), at most 15 seconds
check_online() {
    ui spin --title "Checking the internet connection" -- bash -c "$(declare -f online); nm-online -s -q -t 15; online"
}

step_network() {
    local -a options
    if check_online; then skipped=yes; return 0; fi
    while true; do
        screen "No internet connection" "Oblio installs fine without it. If you join your Wi-Fi now, the installed system will know it."
        options=("Continue without|skip" "Check again|retry" "Quit|quit")
        [[ -z $(wifi_cards) ]] || options=("Connect to Wi-Fi|wifi" "${options[@]}")
        case $(choose "What now?" "${options[@]}") in
            wifi)  if join_wifi; then return 0; fi ;;
            retry) if check_online; then return 0; fi ;;
            skip)  return 0 ;;
            quit)  quit now ;;
        esac
    done
}

wifi_cards() {
    local d
    for d in /sys/class/net/*; do
        if [[ -e $d/phy80211 ]]; then echo "${d##*/}"; fi
    done
}

# "open:NAME", "password:NAME" or "company:NAME" per network, strongest first
wifi_networks() {
    nmcli -t -f SECURITY,SSID device wifi list ifname "$1" --rescan yes 2>/dev/null | awk '{
        i = index($0, ":"); sec = substr($0, 1, i - 1); name = substr($0, i + 1)
        gsub(/\\:/, ":", name); gsub(/\\\\/, "\\", name)
        if (name == "" || seen[name]++) next
        print (sec ~ /802\.1X/ ? "company" : sec == "" || sec == "--" || sec == "OWE" ? "open" : "password") ":" name }'
}

join_wifi() {
    local card network name kind password label try
    local -a cards networks options command
    nmcli radio wifi on 2>/dev/null || true
    mapfile -t cards < <(wifi_cards)
    card=${cards[0]}
    if (( ${#cards[@]} > 1 )); then
        card=$(choose "Which Wi-Fi card?" "${cards[@]}") || return 1
    fi

    while true; do
        screen "Wi-Fi" "Looking for networks..."
        # a card that was only just switched on finds nothing at first
        for try in 1 2 3; do
            mapfile -t networks < <(wifi_networks "$card")
            (( ${#networks[@]} == 0 && try < 3 )) || break
            sleep 2
        done
        screen "Wi-Fi" "Pick your network. Esc goes back."
        options=()
        for network in "${networks[@]}"; do
            label=${network#*:}
            case $network in
                open:*)    label+="  (no password)" ;;
                company:*) label+="  (company or school login)" ;;
            esac
            options+=("${label//|/ }|$network")
        done
        options+=("Look again|again" "A hidden network (type its name)|hidden" "Back|back")
        network=$(choose "Networks" "${options[@]}") || return 1
        kind=${network%%:*} name=${network#*:}
        case $network in
            back)  return 1 ;;
            again) continue ;;
            company:*)
                alert "$name wants a user name too, which this installer can't ask for. Join it after installing."
                pause "Back"; continue ;;
            hidden)
                name=$(ui input --header "Network name" --placeholder "exactly as it's spelled") || continue
                [[ -n $name ]] || continue ;;
        esac

        command=(nmcli --wait 40 device wifi connect "$name")
        if [[ $kind != open ]]; then
            password=$(ui input --password --header "Password for $name" --placeholder "") || continue
            [[ -z $password ]] || command+=(password "$password")
        fi
        command+=(ifname "$card")
        [[ $kind != hidden ]] || command+=(hidden yes)

        screen "Wi-Fi" "Connecting to $name..."
        if "${command[@]}" >/dev/null 2>&1; then
            if ! check_online; then
                note "Connected to $name, but the internet doesn't answer. Hotels and cafes often want a login page first." \
                    "That's fine for installing."
                pause "Continue"
            fi
            return 0
        fi
        # a wrong password would go along to the installed system
        nmcli connection delete id "$name" >/dev/null 2>&1 || true
        alert "Couldn't connect to $name. Is the password right?"
        pause "Try again"
    done
}
