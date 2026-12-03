# Architecture de Kraken

## Schéma

```mermaid
flowchart LR
  dev[git push / PR<br>dépôt de job] --> detect
  subgraph CI[GitHub Actions : kraken.yml réutilisable]
    detect[detect] --> manifeste[manifeste<br>JSON Schema] --> lint[lint] --> tests[tests] --> build[build image]
  end
  build -->|main seulement| ghcr[(GHCR<br>image:sha)]
  ghcr --> deploy[deploy-dev<br>render_dag]
  deploy -->|deploy key| depots[(dépôt deployments<br>dags/dev, dags/prod)]
  depots -->|git-sync| airflow[Airflow<br>DockerOperator]
  ghcr -.->|docker pull par digest| airflow
```

Sur une PR, la CI s'arrête après le build : ni push sur GHCR, ni déploiement. Sur `main`, l'image est poussée puis le DAG est déployé, seulement si le dépôt contient un `kraken.yml`.

## Dépôts

| Dépôt | Rôle |
|---|---|
| `kraken` | la plateforme : workflow réutilisable, images, scripts, schéma, Airflow, docs |
| `deployments` | uniquement les DAGs générés par la CI, jamais modifiés à la main, protégé sur `main` |
| dépôts de jobs | un job data chacun (python, dbt ou notebook) + un `ci.yml` de 10 lignes |

```
kraken/
├── images/<type>/Dockerfile.standalone   job sans Dockerfile
├── images/<type>/Dockerfile.base         image de base avec ONBUILD (publiée sur GHCR)
├── images/dockerignore                   .dockerignore par défaut des jobs
├── .github/workflows/kraken.yml          workflow réutilisable (on: workflow_call)
├── .github/workflows/images.yml          CI de kraken : construit et publie les images de base
├── scripts/detect.sh                     détection du type de job
├── scripts/validate_manifest.py          validation de kraken.yml
├── scripts/render_dag.py                 kraken.yml -> DAG Airflow
├── schema/kraken.schema.json             JSON Schema du manifeste
├── airflow/docker-compose.yml            Airflow + git-sync du dépôt deployments
└── docs/
```

## Détection

`scripts/detect.sh` regarde uniquement la racine du dépôt de job :

| Type | Règle | Lint | Tests | Exécution |
|---|---|---|---|---|
| dbt | `dbt_project.yml` | sqlfluff | `dbt build` (run + test) | `dbt build` (DuckDB) |
| notebook | `main.ipynb` | nbqa ruff | papermill (smoke run) | papermill |
| python | `requirements.txt` et `app/main.py` | ruff | pytest (+ porte qualité `tests/test_quality.py`) | `python -m app.main` |

Exactement une règle doit correspondre, sinon le pipeline échoue avec un message qui liste les types trouvés, par exemple :
`kraken: 2 types détectés (dbt, python) — un dépôt doit correspondre à exactement un type.`

Pour tous les types, les dépendances de test viennent de `requirements-dev.txt` s'il existe.

## Étapes du pipeline

| Job GitHub | Étapes | PR | main |
|---|---|---|---|
| `kraken / lint-test` | detect, validation du manifeste, lint, tests, rapports en artefact | oui | oui |
| `kraken / build-push` | build du `Dockerfile` du job s'il existe, sinon de `images/<type>/Dockerfile.standalone` ; push GHCR | build seul | build + push |
| `kraken / deploy-dev` | `render_dag.py` puis push du DAG dans `deployments/dags/dev/` | non | si `kraken.yml` |
| `deploy-prod` (dans le `ci.yml` du job) | après approbation dans l'environnement `prod`, même DAG dans `dags/prod/` | non | si `kraken.yml` |

Un échec à n'importe quelle étape arrête la suite : pas d'image publiée, pas de déploiement. `lint-test` contient toutes les vérifications parce que c'est le check exigé par le ruleset de `main`.

L'image est taguée `ghcr.io/<owner>/<dépôt-job>:<sha>` avec les labels OCI `org.opencontainers.image.revision` et `org.opencontainers.image.source`.

## Images

- Basées sur `python:3.12-slim` (image officielle), utilisateur `app` non-root.
- Images propres : `pip --no-cache-dir --no-compile`, `.dockerignore` par défaut (sans `.git`, tests, rapports, `requirements-dev.txt`).
- `Dockerfile.base` met les `COPY` et `RUN pip install` du job dans des `ONBUILD` : un job peut se contenter de `FROM ghcr.io/userwhocode/kraken-python`.
- Les images de base se construisent sans contexte (`docker build - < images/dbt/Dockerfile.base`) et sont publiées par `.github/workflows/images.yml`.
- dbt : l'image définit `DBT_PROFILES_DIR=/app`, le `profiles.yml` du job utilise l'adaptateur DuckDB.

## Manifeste `kraken.yml`

| Champ | Type | Obligatoire | Défaut | Dans le DAG |
|---|---|---|---|---|
| `schedule` | cron à 5 champs ou preset `@daily` | oui | — | `schedule` |
| `retries` | entier de 0 à 10 | non | 0 | `retries` |
| `retry_delay_minutes` | entier de 1 à 1440 | non | 5 | `retry_delay` |
| `timeout_minutes` | entier de 1 à 1440 | non | 60 | `execution_timeout` |
| `env` | dictionnaire texte → texte, non secret | non | `{}` | `environment` du conteneur |

Validé dès la PR par `scripts/validate_manifest.py` contre `schema/kraken.schema.json` (champs inconnus refusés), puis bornes du cron (heure 0-23…). Les secrets vont dans les Connections/Variables Airflow, jamais dans le manifeste.

## Déclencheurs

| Événement | Ce qui tourne |
|---|---|
| PR sur un dépôt de job | lint-test, build (sans push) |
| push sur `main` d'un dépôt de job | tout le pipeline jusqu'à `deploy-dev` ; pour kraken-bootstrap, `deploy-prod` attend ensuite l'approbation |
| push / PR sur `kraken` | `images.yml` : lint des scripts, build des 3 images de base (push depuis `main`) |
| toutes les 30 s | git-sync tire `deployments` dans Airflow |
| `schedule` du manifeste | Airflow lance le conteneur du job |

## Preuves d'exécution

Les rapports sont publiés en artefact `test-report` de chaque run :

- python : rapports JUnit `junit-unit.xml` et `junit-quality.xml` ;
- dbt : `run_results.json` et `manifest.json` ;
- notebook : notebook exécuté `main.out.ipynb`.

Exemples :
- python (kraken-bootstrap, revert du Lab 4) : https://github.com/UserWhoCode/kraken-bootstrap/actions/runs/46890225183
- dbt (velos-dbt, PR #1) : https://github.com/UserWhoCode/velos-dbt/actions/runs/47000095103
- notebook (velos-notebook, PR #1) : https://github.com/UserWhoCode/velos-notebook/actions/runs/47000136665
- PR bloquée par la porte qualité (doublon de station_id) : https://github.com/UserWhoCode/kraken-bootstrap/pull/13
- liste des runs : https://github.com/UserWhoCode/kraken-bootstrap/actions

Dépôts d'exemple de l'enseignant (`kraken-sample-*`), branchés avec `scripts/demo.sh` :
- test cassé, PR approuvée et bloquée : https://github.com/UserWhoCode/kraken-sample-python-broken-test/pull/1
- manifeste invalide, PR approuvée et bloquée : https://github.com/UserWhoCode/kraken-sample-python-broken-manifest/pull/1
- deux types, PR approuvée et bloquée : https://github.com/UserWhoCode/kraken-sample-two-types/pull/1
- rollback sur `kraken-sample-python` : PR du `schedule` https://github.com/UserWhoCode/kraken-sample-python/pull/2 et sa PR de revert https://github.com/UserWhoCode/kraken-sample-python/pull/3
- dépôts avec un `Dockerfile` d'une ligne (`FROM ghcr.io/userwhocode/kraken-<type>`) : `kraken-sample-python-dockerfile`, `kraken-sample-dbt-dockerfile`, `kraken-sample-notebook-dockerfile`
