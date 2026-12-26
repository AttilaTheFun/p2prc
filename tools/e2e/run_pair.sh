#!/bin/bash
# Two simulators: A creates an identity and shows a pairing code, B opens the
# invite link, they pair, each sends a message, each must see both; then A
# goes back to the inbox and into the thread again (onDisappear / task cancel).
set -u
HERE=$(cd "$(dirname "$0")" && pwd); ROOT=$(cd "$HERE/../.." && pwd); E=$HERE/out; mkdir -p "$E"
# Two iOS simulators by UDID (pairing needs two): set CONVO_E2E_SIM_A/B.
# CONVO_E2E_RELAY=1: the peer link through the nodes' TURN alone
# (driver.js's relay=1), its candidate pair in the log.
R=""; [ "${CONVO_E2E_RELAY:-}" = 1 ] && R="&relay=1"
A=${CONVO_E2E_SIM_A:-7FCDAC0F-C4C3-4EA6-8554-B3787574679F}; B=${CONVO_E2E_SIM_B:-8339C995-35E0-4AD8-9BEB-3311236D6958}
# A command under a time limit (perl's alarm: macOS has no timeout(1)).
limit(){ perl -e 'alarm shift; exec @ARGV' "$@"; }
log(){ echo "$(date +%T) $*" >> $E/pair.log; }
cmd(){ echo "$2" >> $E/cmds.txt.$1; }
# waitfor who pattern seconds: until that side's latest screen text matches.
waitfor(){ for i in $(seq 1 $3); do sleep 1; lastof $1 'text:' | grep -qE "$2" && return 0; done; log "$1 timed out waiting for: $2"; return 1; }
lastof(){ grep "\"who\": *\"$1\"" $E/weblog.txt 2>/dev/null | grep "$2" | tail -1 | sed -E 's/.*"m": *"//; s/"}$//'; }
openwait(){ for t in 1 2 3 4; do limit 60 xcrun simctl openurl $1 "$2" >/dev/null 2>&1; for i in $(seq 1 30); do sleep 2; grep -q "\"who\": *\"$3\",\"t\":[0-9]*,\"m\":\"text: ." $E/weblog.txt 2>/dev/null && return 0; done; log "$3 not loaded yet, reopening"; done; return 1; }
# A screenshot, taken in the background and waited for until its image is
# whole (its size the same for two seconds), 3 minutes at most, then stopped:
# on CI simctl io has written its image and never returned (0.3.1's third
# proof), and taken over a minute to write it (its fourth). Stopped by
# SIGKILL: it outlives a SIGTERM, which held the wait for it until the
# run's limit (0.3.1's fifth proof).
shot(){ rm -f "$2"; xcrun simctl io $1 screenshot --mask=black "$2" >/dev/null 2>&1 & local pid=$! last=-1 size; for i in $(seq 1 90); do sleep 2; kill -0 $pid 2>/dev/null || break; size=$(stat -f %z "$2" 2>/dev/null || echo 0); [ "$size" -gt 0 ] && [ "$size" = "$last" ] && break; last=$size; done; kill -KILL $pid 2>/dev/null; wait $pid 2>/dev/null; [ -s "$2" ] || log "${1:0:8} no screenshot after 3 minutes: $(basename "$2")"; }
# Safari reloads every open tab once, a few minutes after a fresh simulator
# boots ("Reloading non-hibernated tabs due to web content filter change" in
# its log). That can land anywhere in a run: the page is back at the inbox,
# what was typed and not sent is gone, and the two have to connect again
# (about half a minute). So a message is typed again until its own side
# shows it, and a picture is taken only of a connected pair.
#
# say who text: that side sends it, three tries.
say(){ local t; for t in 1 2 3; do
  inthread $1; cmd $1 "type:$2"; sleep 2; cmd $1 'send'; waitfor $1 "^text: peer-.*$2" 15 && return 0; log "$1 sending again, try $t: $2"
done; return 1; }
# The other side's dot as that side shows it now: online, idle or none.
asked=0
presence(){ local p; asked=$((asked+1)); cmd $1 "presence $asked"; for i in 1 2 3 4 5; do sleep 1; p=$(lastof $1 "\"m\":\"presence $asked " | sed 's/.* //'); [ -n "$p" ] && break; done; dot=${p:-none}; }
# connected who: both in the thread with a green dot, and "Delivered" (or, later, "Attested") under
# who's message (the last one); two minutes at most.
connected(){ local a b end=$((SECONDS+120)); while [ $SECONDS -lt $end ]; do
  inthread a; inthread b; presence a; a=$dot; presence b; b=$dot
  [ "$a $b" = "online online" ] && lastof $1 'text:' | grep -qE 'Delivered|Attested' && return 0
done; log "not connected after 2 minutes (a's dot: $a, b's dot: $b, $1: $(lastof $1 'text:' | tail -c 40))"; return 1; }
# Safari's keyboard laid out right on a side. Now and then Safari takes the
# keyboard for 100 points shorter than it is (a race of its own, seen on a Mac
# VM too, and more often where the simulator is slow): its address label then
# sits behind the keys and the page's composer under their toolbar. The page is
# then covered by 230 points, not 330 (measured on the iPhone 18 Pro, iOS 27.2;
# 280 lies between them, and a phone with a shorter keyboard needs its own); the
# keyboard is closed and opened again until it's right, six tries at most.
#
# While the keyboard comes up Safari scrolls the page and back, up to 12 seconds
# on a slow simulator, and passes through the right numbers on the way: so it's
# right when two readings in a row are, unscrolled and the composer above it.
# It can also take long to come up, or not come back once it's closed: a try
# waits up to 8 readings (less where it stands still at a wrong height), and a
# keyboard that's right is left as it is.
covered(){ asked=$((asked+1)); c=; w=; cmd $1 "js:(()=>{const v=visualViewport,t=document.querySelector('textarea');return 'covered $asked '+(t&&Math.abs(v.offsetTop)<2&&Math.abs(scrollY)<2&&t.getBoundingClientRect().bottom<=v.height+1?'settled ':'moving ')+Math.round(innerHeight-v.height)})()"
  for i in 1 2 3 4 5 6 7 8; do sleep 1; c=$(lastof $1 '"m":"js covered '"$asked "); [ -n "$c" ] && break; done; w=$(echo "$c" | awk '{print $(NF-1)}'); c=${c##* }; [ "$w" = settled ] && [ "${c:-0}" -ge 280 ]; }
focus(){ cmd $1 "js:document.querySelector('textarea').focus()"; }
reopen(){ cmd $1 "js:document.querySelector('textarea').blur()"; sleep 4; focus $1; sleep 3; }
keyboard(){ local t n last right; for t in 1 2 3 4 5 6; do
  last=; right=0; for n in 1 2 3 4 5 6 7 8; do
    if covered $1; then right=$((right+1)); [ $right = 2 ] && return 0; continue; fi
    right=0; [ "$w" = settled ] && [ "${c:-0}" -gt 100 ] && [ "$c" = "$last" ] && break; last=$c; sleep 1
  done
  log "$1 keyboard laid out wrong or not up (the page covered by ${c:-?} points, ${w:-no answer}): opening it again, try $t"; reopen $1
done; log "$1 keyboard still laid out wrong or not up (the page covered by ${c:-?} points, ${w:-no answer})"; return 1; }
# letters who file: false if the keyboard in that picture shows small letters.
# It should show capitals, as the composer is empty. It can show small ones, and
# suggestions for the message just sent, well after the composer was emptied:
# it has missed that the text is gone. Waiting isn't known to help, so it's
# opened again. Letters it can't tell are logged and left alone.
letters(){ local l; l=$(limit 60 $E/keyletters "$2" 2>/dev/null); [ "$l" = small ] && { log "$1 keyboard shows small letters over an empty composer"; return 1; }
  [ "$l" = capital ] || log "$1 keyboard's letters can't be told (${l:-no answer})"; return 0; }
# shotstill sim file: a picture of a page that stands still. Safari can draw the
# page seconds after its numbers are right (until then its title is halfway
# down, or its top bar or composer missing): so pictures are taken, 2 seconds or
# more apart, until two in a row show the same: eight at most, in 6 minutes.
# False if none did. Only after keyboard(): while the numbers are still wrong,
# two pictures can be the same and both wrong.
shotstill(){ local n l end=$((SECONDS+360)); shot $1 "$2"; for n in 1 2 3 4 5 6 7; do
  [ $SECONDS -lt $end ] || break
  [ -s "$2" ] && mv "$2" "$2.last"; sleep 2; shot $1 "$2"
  [ -s "$2" ] || { log "${1:0:8} the next picture failed: taking it again"; continue; }
  [ -s "$2.last" ] || continue
  l=$(limit 60 $E/keyletters "$2.last" "$2" 2>/dev/null)
  [ "$l" = still ] && { rm -f "$2.last"; return 0; }
  log "${1:0:8} page still moving as its picture was taken (${l:-no answer}): taking it again"
done; [ -s "$2" ] || mv "$2.last" "$2" 2>/dev/null; rm -f "$2.last"; log "${1:0:8} no two pictures in a row showed the same"; return 1; }
# picture who sim file last: that side's thread, of a connected pair before
# and after it; "last" is who sent the last message. b's is the composer's, its
# keyboard up (a reload closes it) and laid out the same before and after the
# picture. Five tries, then it isn't counted, and the proof fails: the last
# picture stays, to look at.
#
# This makes a wrong picture rare, not impossible: Safari doesn't tell when it
# has drawn what its numbers say. A person still looks at the proof's pictures.
pictured=0
picture(){ local t was; for t in 1 2 3 4 5; do
  connected $4 || return 1
  [ $1 = a ] || { focus $1; keyboard $1 || return 1; was=$c; }
  shotstill $2 "$3" || continue
  if [ $1 != a ]; then
    covered $1 && [ "$c" = "$was" ] || { log "$1 keyboard moved as its picture was taken (the page covered by ${c:-?} points, ${w:-no answer}, not $was): again, try $t"; continue; }
    letters $1 "$3" || { reopen $1; continue; }
  fi
  presence $1
  [ $dot = online ] && { pictured=$((pictured+1)); return 0; }
  log "$1 lost the connection as its picture was taken: again, try $t"
done; log "$1 no right picture in $t tries"; return 1; }
# Onboard after the recovery phrase: the switch, then Continue, retried until
# the inbox shows (a cold first load can still be drawing when Continue is
# pressed); a retry is logged with the switch's state.
# Create the identity: the tap retried until the recovery phrase shows (a
# first page can still be drawing when the tap lands, and nothing comes of it).
# Onboarding creates it again when it finds the first page back (Safari can
# reload a tab in the simulator, losing the identity not yet saved).
create(){ waitfor $1 'Create a new identity' 60; for t in 1 2 3 4; do cmd $1 'text:Create a new identity'; waitfor $1 'Your recovery phrase' 15 && return 0; log "$1 create retry $t"; done; return 1; }
# Back into the conversation, if the page has gone to the inbox (it reloads at
# times and starts there): its row tapped until the thread is drawn.
inthread(){ for t in 1 2 3; do lastof $1 'text:' | grep -q '^text: peer-' && return 0; log "$1 at the inbox: opening the conversation again"; cmd $1 'row'; waitfor $1 '^text: peer-' 8 && return 0; done; return 1; }
onboard(){ for t in 1 2 3 4; do if lastof $1 'text:' | grep -q 'Create a new identity'; then log "$1 back at the start (the page reloaded): creating again"; create $1; sleep 2; fi; cmd $1 'toggled'; sleep 2; lastof $1 '"m":"toggled ' | grep -q 'toggled true' || cmd $1 'toggle'; sleep 2; cmd $1 'text:Continue'; waitfor $1 "$2" 20 && return 0; log "$1 onboarding retry $t (switch: $(lastof $1 '"m":"toggled ' | sed 's/.*toggled //'))"; done; return 1; }
# Tells a keyboard's capitals from small letters, and a page that moves from one that stands still (keyletters.swift);
# without it no picture counts.
rm -f $E/keyletters; limit 300 xcrun swiftc -O $HERE/keyletters.swift -o $E/keyletters >&2 || echo "run_pair: keyletters.swift didn't build" >&2
# The built site, by the execution root (CI's Bazel makes no bazel-out link in the checkout).
W=$(cd "$ROOT" && echo "$(bazel info execution_root 2>/dev/null)/$(bazel cquery --output=files //applications/p2prc_web 2>/dev/null | head -1)")
rm -rf $E/site && cp -R "$W" $E/site && chmod -R u+w $E/site && cp $HERE/driver.js $E/site/
python3 -c "
p='$E/site/index.html'; s=open(p).read(); open(p,'w').write(s.replace('<head>','<head><script src=\"/driver.js\"></script>',1))"
# The page's server, stopped by the pid it was started with (a run cut short
# leaves its own behind), and only if that is still the server.
stopserver(){ local pid; pid=$(cat $E/server.pid 2>/dev/null) && ps -p "$pid" -o command= 2>/dev/null | grep -q cmdserver.py && kill "$pid"; rm -f $E/server.pid; }
stopserver; rm -f $E/cmds.txt.* $E/weblog.txt $E/pair.log
(cd $E/site && { nohup python3 $HERE/cmdserver.py 8765 $E/weblog.txt $E/cmds.txt >/dev/null 2>&1 & echo $! > $E/server.pid; })
# Each simulator erased and booted under a time limit, and booted once more
# if it isn't up in 5 minutes: a boot that fails leaves `bootstatus -b`
# waiting for ever (a release's proof hung there until the job's timeout).
up(){ limit 300 xcrun simctl bootstatus $1 -b >/dev/null 2>&1; }
for D in $A $B; do
  log "${D:0:8} erasing and booting"; echo "run_pair: ${D:0:8} erasing and booting" >&2
  limit 60 xcrun simctl shutdown $D >/dev/null 2>&1; limit 180 xcrun simctl erase $D; limit 120 xcrun simctl boot $D
done
for D in $A $B; do
  up $D && continue
  log "${D:0:8} not up after 5 minutes: booting it again"; echo "run_pair: ${D:0:8} not up, booting again" >&2
  limit 60 xcrun simctl shutdown $D >/dev/null 2>&1; limit 120 xcrun simctl boot $D; up $D || { log "${D:0:8} did not boot"; exit 1; }
done
log "sims up"; echo "run_pair: sims up" >&2
openwait $A "http://127.0.0.1:8765/index.html?who=a$R" a
create a; sleep 2; onboard a 'Inbox|No conversations'
waitfor a 'Inbox|No conversations' 60
# The pairing code: New Conversation, then Show a Pairing Code, each tapped
# again until its screen shows (a tap can land before the view takes it).
for code in 1 2 3; do
  for try in 1 2 3 4; do lastof a 'text:' | grep -q 'Show a Pairing Code' && break; cmd a 'aria:New Conversation'; waitfor a 'Show a Pairing Code' 8 && break; done
  cmd a 'text:Show a Pairing Code'; waitfor a 'Scan the code|have them scan' 30 && break; log "a pairing code retry $code: $(lastof a 'text:' | cut -c1-80)"
done
# The invite, asked for again until the page has answered (a slow one takes longer than a moment).
H=; for try in 1 2 3 4 5 6; do sleep 2; cmd a 'hash'; sleep 3; H=$(lastof a 'hash #c=' | sed 's/.*hash //'); [ -n "$H" ] && break; log "a no invite yet, try $try"; done
[ -n "$H" ] || { log "a gave no invite in $try tries"; stopserver; exit 1; }
log "invite ${H:0:30}"
openwait $B "http://127.0.0.1:8765/index.html?who=b$R$H" b
create b; sleep 2; onboard b 'Skip|peer-|Pair|Name'
waitfor b 'Skip|peer-' 120; cmd b 'text:Skip'
waitfor a 'Skip|peer-' 120; cmd a 'text:Skip'
waitfor b 'peer-' 60; cmd b 'row'; waitfor b 'Message|Say something' 30; say b 'hello from b'
waitfor a 'hello from b' 60; cmd a 'row'; waitfor a 'text: peer-' 30; say a 'hello from a'
waitfor b 'hello from a' 60; inthread b; waitfor b '^text: peer-.*hello from a' 30
picture b $B $E/web_composer_b.png a
log "a thread: $(lastof a 'text:')"; log "b thread: $(lastof b 'text:')"
for try in 1 2 3; do cmd a 'aria:Back'; waitfor a 'Inbox' 8 && break; done; log "a inbox: $(lastof a 'text:')"; for try in 1 2 3; do cmd a 'row'; waitfor a 'text: peer-' 8 && break; done; log "a reopened: $(lastof a 'text:')"
say b 'after reopen'; waitfor a 'after reopen' 60; log "a after reopen: $(lastof a 'text:')"
cmd a "js:(()=>{const v=visualViewport,se=document.scrollingElement,ta=document.querySelector('textarea').getBoundingClientRect();const bs=[...document.querySelectorAll('body *')].filter(e=>/after reopen/.test(e.textContent||'')&&!e.children.length);const lb=bs.length?bs[bs.length-1].getBoundingClientRect():null;const vars=[...document.querySelectorAll('[style*=\"--\"]')].map(e=>e.getAttribute('style').match(/--[^;]+/g).join(',')).join(' / ');return JSON.stringify({sy:scrollY,ih:innerHeight,vh:v.height,vt:v.offsetTop,sh:se.scrollHeight,ch:se.clientHeight,ta:[ta.top,ta.bottom],last:lb&&[lb.top,lb.bottom],vars})})()"; sleep 3; log "probe: $(lastof a 'js ')"
picture a $A $E/web_thread.png b
log "pictures of a connected pair: $pictured of 2"
# The peer link can take a retry to come up (the app reconnects after a failed attempt): give it a while before
# recording it.
if [ -n "$R" ]; then for i in $(seq 1 45); do lastof a '"m":"ice ' | grep -q 'ice connected' && lastof b '"m":"ice ' | grep -q 'ice connected' && break; sleep 1; done; fi
log "ice a: $(lastof a '"m":"ice ' | sed 's/.*"m":"//; s/"}$//')"; log "ice b: $(lastof b '"m":"ice ' | sed 's/.*"m":"//; s/"}$//')"
# Each time a page was loaded again, and when: a slow run explains itself.
for who in a b; do grep "\"who\":\"$who\"" $E/weblog.txt | grep '"m":"page loaded"' | sed 1d | sed -E 's/.*"t":([0-9]+)[0-9]{3},.*/\1/' | while read -r at; do log "$who's page loaded again at $(date -r "$at" +%T)"; done; done
log "traps: $(grep -c 'Fatal error' $E/weblog.txt)"
log done
stopserver; limit 60 xcrun simctl shutdown $A >/dev/null 2>&1; limit 60 xcrun simctl shutdown $B >/dev/null 2>&1; log "sims down"
