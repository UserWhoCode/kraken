#!/bin/sh
# Détecte le type d'un dépôt de job à partir des fichiers à sa racine.
# Usage : scripts/detect.sh [dossier]   (affiche dbt, notebook ou python)
set -eu

cd "${1:-.}"

types=""
[ -f dbt_project.yml ] && types="$types dbt"
[ -f main.ipynb ] && types="$types notebook"
[ -f requirements.txt ] && [ -f app/main.py ] && types="$types python"

set -- $types
if [ $# -eq 1 ]; then
  echo "$1"
  exit 0
fi

liste=$(echo $types | sed 's/ /, /g')
if [ $# -eq 0 ]; then
  echo "kraken: aucun type détecté — attendu à la racine : dbt_project.yml (dbt), main.ipynb (notebook) ou requirements.txt + app/main.py (python)." >&2
else
  echo "kraken: $# types détectés ($liste) — un dépôt doit correspondre à exactement un type." >&2
fi
exit 1
