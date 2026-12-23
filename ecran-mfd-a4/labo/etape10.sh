#!/bin/bash
# Étape 10 : quelle forme d'image d'une page web arrive jusqu'à CarPlay (fond coloré) ? Une forme toutes les 14 s.
. labo/commun.sh
# L'écran simulé reste accroché à la première app qui a joué du son : service « À l'écoute » du simulateur remis à zéro.
xcrun simctl terminate "$U" com.apple.mobilesafari; xcrun simctl terminate "$U" fr.perso.mfd
ps ax | grep '[m]ediaremoted' | cut -c1-200
ps ax | grep '[m]ediaremoted' | grep -i simruntime | awk '{print $1}' | xargs kill -9; sleep 4; vue 0
cp labo/pochette.html /tmp/web/; python3 - <<'P'
import zlib,struct
w=600; raw=b''.join(b'\0'+b'\xff\xff\xff'*w for _ in range(w))
def ch(t,d): return struct.pack('>I',len(d))+t+d+struct.pack('>I',zlib.crc32(t+d))
open('/tmp/web/carre.png','wb').write(b'\x89PNG\r\n\x1a\n'+ch(b'IHDR',struct.pack('>IIBBBBB',w,w,8,2,0,0,0))+ch(b'IDAT',zlib.compress(raw))+ch(b'IEND',b''))
P
xcrun simctl openurl "$U" "http://localhost:8123/pochette.html"; sleep 5; ./clic tel 200 400; sleep 2; tel 0
./clic carplay 53 452; sleep 2; ./clic carplay 371 125; sleep 3
for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16; do vue $i; sleep 4; done
xcrun simctl spawn "$U" log show --last 90s --style compact --predicate 'eventMessage CONTAINS[c] "artwork" AND (process CONTAINS[c] "carplay" OR process CONTAINS[c] "mediaremoted" OR process CONTAINS[c] "webkit")' 2>/dev/null | cut -c1-300 | tail -150 > "$OUT/journal.txt"
heure fini
