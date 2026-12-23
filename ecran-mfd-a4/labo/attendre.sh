#!/bin/bash
# Attend sur la branche le programme de l'étape demandée, puis le lance (10 min au plus). Le simulateur reste allumé entre les étapes.
n=$1; d=ecran-mfd-a4/labo
for i in $(seq 1 120); do
  git fetch -q --depth 1 origin claude/sweet-dirac-a311rs
  if git cat-file -e "FETCH_HEAD:$d/etape$n.sh" 2>/dev/null; then git checkout -q -f FETCH_HEAD; ETAPE=$n bash labo/etape$n.sh; exit 0; fi
  if git cat-file -e "FETCH_HEAD:$d/fin" 2>/dev/null; then echo terminé; exit 0; fi
  sleep 5
done
