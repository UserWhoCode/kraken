# Runbook

## Démarrer Airflow

Prérequis : Docker Desktop lancé (intégration WSL activée).

```bash
cd kraken/airflow
docker compose -p lab4 up -d          # http://localhost:8080
docker compose -p lab4 stop           # arrêter sans perdre l'historique (jamais down)
```

git-sync tire le dépôt `deployments` toutes les 30 s : un nouveau DAG apparaît dans Airflow environ 1 min après le déploiement. Linux : `group_add` doit valoir le GID de `/var/run/docker.sock` (`stat -c %g /var/run/docker.sock`).

## Ajouter un job

1. Créer le dépôt public `UserWhoCode/<job>` avec, à la racine, un seul des trois types :
   `requirements.txt` + `app/main.py` (python), `dbt_project.yml` + `profiles.yml` DuckDB (dbt) ou `main.ipynb` (notebook).
2. Ajouter `.github/workflows/ci.yml` :
   ```yaml
   name: kraken
   on:
     push:
     pull_request:
   permissions:
     contents: read
     packages: write
   jobs:
     kraken:
       uses: UserWhoCode/kraken/.github/workflows/kraken.yml@main
       secrets:
         KRAKEN_DEPLOY_KEY: ${{ secrets.KRAKEN_DEPLOY_KEY }}
   ```
3. Ajouter un `kraken.yml` pour être déployé (sinon : build seul, pas de DAG).
4. Secret `KRAKEN_DEPLOY_KEY` : la clé privée d'une deploy key **avec écriture** sur `deployments`.
5. Ruleset sur `main` : PR obligatoire, 1 review, checks `kraken / lint-test`, `kraken / build-push` et `kraken / deploy-dev` (tous les jobs de la PR).
   Inviter les autres membres du groupe en écriture, sinon ils ne peuvent pas approuver.
6. Rien à faire pour GHCR : le paquet est lié au dépôt public et devient public lui aussi, Airflow peut tirer l'image sans login.
7. Optionnel : un `Dockerfile` d'une ligne `FROM ghcr.io/userwhocode/kraken-<type>` pour utiliser l'image de base.

`scripts/demo.sh` fait les points 1 à 5 en une commande.

## Déployer

1. Branche, commit, PR. La CI fait detect, manifeste, lint, tests et build.
2. Review par un autre membre, puis fusion.
3. Sur `main` : push de l'image sur GHCR, `deploy-dev` écrit `dags/dev/<job>-dev.py` dans `deployments`.
4. Si le job a le job `deploy-prod` : un autre membre ouvre le run, **Review deployments**, coche `prod`, **Approve and deploy**.
5. Dans Airflow : activer le DAG `<job>-dev`, le déclencher, vérifier le run et ses logs.

## Rollback

On ne touche jamais à `deployments` à la main : on annule le commit fautif dans le dépôt de job.

```bash
git switch main && git pull && git log --oneline -5
git switch -c revert-<sujet>
git revert --no-edit <sha du commit fautif, pas le merge>
git push -u origin revert-<sujet>
gh pr create --base main --title "revert <sujet>" --body ""
```

Après fusion, la CI reconstruit une image sous le nouveau SHA et redéploie le DAG (nouveau digest). Relancer un vieux run n'est pas un rollback : `deploy-dev` refuse un commit qui n'est pas le dernier de `main`.

## Dépannage

| Symptôme | Cause | Correction |
|---|---|---|
| `kraken: 2 types détectés (…)` | plusieurs fichiers de type à la racine | garder un seul type, déplacer le reste dans un sous-dossier |
| `ERREUR manifeste : …` | `kraken.yml` ne respecte pas le schéma | corriger le champ indiqué (voir `docs/architecture.md`) |
| `Permission denied (publickey)` au checkout de `deployments` | secret `KRAKEN_DEPLOY_KEY` absent ou mal copié | recoller la clé privée complète (lignes BEGIN/END) |
| `n'est pas le dernier commit de main` | vieux run relancé | suivre le dernier run ; pour revenir en arrière, `git revert` |
| DAG en échec `pull access denied` | paquet GHCR privé | rendre le paquet public |
| `Permission denied` sur `docker.sock` dans Airflow | mauvais GID dans `group_add` | mettre la valeur de `stat -c %g /var/run/docker.sock` |
