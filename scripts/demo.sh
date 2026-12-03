#!/bin/bash
# Branche un dossier de job sur Kraken : dépôt public, secret, ruleset, branche et PR.
# Usage : scripts/demo.sh <dossier-du-job> <nom-du-depot>
# La clé privée de la deploy key (écriture sur deployments) est lue dans $KRAKEN_KEY (défaut ~/kraken-demo).
set -euo pipefail

SRC=$(cd "$1" && pwd)
NAME=$2
OWNER=UserWhoCode
KEY=${KRAKEN_KEY:-$HOME/kraken-demo}
KRAKEN=$(cd "$(dirname "$0")/.." && pwd)

# On vérifie avant de créer quoi que ce soit (le message d'erreur est le même que dans la CI)
TYPE=$("$KRAKEN/scripts/detect.sh" "$SRC") || true
echo "Type détecté en local : ${TYPE:-aucun ou plusieurs (la CI sera rouge à detect)}"
[ -f "$KEY" ] || { echo "Clé introuvable : $KEY"; exit 1; }

gh repo create "$OWNER/$NAME" --public --add-readme
gh secret set KRAKEN_DEPLOY_KEY -R "$OWNER/$NAME" < "$KEY"

# Tous les jobs de la PR sont requis (un job sauté compte comme réussi, donc ça ne bloque pas une PR saine)
gh api -X POST "repos/$OWNER/$NAME/rulesets" --input - > /dev/null <<'EOF'
{
  "name": "protect-main",
  "target": "branch",
  "enforcement": "active",
  "conditions": {"ref_name": {"include": ["~DEFAULT_BRANCH"], "exclude": []}},
  "rules": [
    {"type": "deletion"},
    {"type": "non_fast_forward"},
    {"type": "pull_request", "parameters": {
      "required_approving_review_count": 1,
      "dismiss_stale_reviews_on_push": false,
      "require_code_owner_review": false,
      "require_last_push_approval": false,
      "required_review_thread_resolution": false}},
    {"type": "required_status_checks", "parameters": {
      "strict_required_status_checks_policy": false,
      "required_status_checks": [
        {"context": "kraken / lint-test"},
        {"context": "kraken / build-push"},
        {"context": "kraken / deploy-dev"}]}}
  ]
}
EOF
echo "Ruleset protect-main créé (PR, 1 review, CI verte)"

# Les autres membres du groupe doivent être collaborateurs pour pouvoir approuver la PR
for membre in ArthurMns C4rpz; do
  gh api -X PUT "repos/$OWNER/$NAME/collaborators/$membre" -f permission=push > /dev/null
done
echo "ArthurMns et C4rpz invités : accepter sur https://github.com/$OWNER/$NAME/invitations"

WORK=$(mktemp -d)
gh repo clone "$OWNER/$NAME" "$WORK" -- -q
cd "$WORK"
git switch -q -c ajout-job
tar -C "$SRC" --exclude=.git --exclude=.github -cf - . | tar -xf -
mkdir -p .github/workflows
cat > .github/workflows/ci.yml <<EOF
name: kraken

on:
  push:
  pull_request:

permissions:
  contents: read
  packages: write

jobs:
  kraken:
    uses: $OWNER/kraken/.github/workflows/kraken.yml@main
    secrets:
      KRAKEN_DEPLOY_KEY: \${{ secrets.KRAKEN_DEPLOY_KEY }}
EOF
git add -A
git commit -q -m "ajout du job $NAME"
git push -q -u origin ajout-job
gh pr create --base main --title "Ajout du job $NAME" --body "Job branché sur Kraken."
