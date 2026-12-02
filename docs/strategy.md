# Stratégie CI/CD de Kraken

Objectif : aucun geste manuel entre un commit et une exécution planifiée. Un `git push` sur `main` d'un dépôt de job suffit pour que le job tourne dans Airflow, avec une image testée et traçable.

Kraken est fait de blocs indépendants, construits pendant les labs. Chaque bloc ne connaît du suivant qu'un contrat simple (un fichier, une image, un dépôt Git), donc on peut en remplacer un sans toucher aux autres.

| Bloc | Outil choisi | Contrat avec le bloc suivant |
|---|---|---|
| Conteneurisation | Docker (`images/<type>/`) | une image Docker |
| CI | GitHub Actions (workflow réutilisable) | une image sur GHCR, taguée par SHA |
| Manifeste | `kraken.yml` + JSON Schema | un fichier YAML validé |
| Déploiement | GitOps : dépôt `deployments` + git-sync | un fichier DAG dans Git |
| Orchestration | Airflow + `DockerOperator` | lance l'image à l'heure prévue |

## Outil de CI : GitHub Actions comparé à GitLab CI

| Critère | GitHub Actions | GitLab CI |
|---|---|---|
| Efficacité | Runners hébergés gratuits pour les dépôts publics, démarrage rapide, cache pip et cache Docker (`type=gha`) intégrés. | Runners partagés gratuits mais limités en minutes, sinon il faut héberger son propre runner. |
| Maintenabilité | Workflow réutilisable (`workflow_call`) : la CI est écrite une fois dans `kraken`, chaque job l'appelle en 10 lignes. Actions officielles (checkout, docker) maintenues par GitHub et Docker. | `include:` et templates permettent la même chose, mais il faudrait migrer tous les dépôts. |
| Intégration | Code, PR, rulesets, environnements (`prod` avec approbation), secrets et GHCR au même endroit. | Équivalent complet (registry, environnements), mais nos dépôts sont sur GitHub. |
| Coût | Gratuit pour des dépôts publics. | Gratuit dans la limite des minutes. |

Choix : GitHub Actions, parce que nos dépôts sont déjà sur GitHub et que le workflow réutilisable couvre exactement le besoin « une plateforme, plusieurs jobs ». Jenkins a été écarté : il faut héberger et maintenir le serveur et ses plugins nous-mêmes.

## Orchestrateur : Airflow comparé à Dagster

| Critère | Airflow | Dagster |
|---|---|---|
| Efficacité | Planification cron native, `retries`, `execution_timeout`, `DockerOperator` pour lancer n'importe quelle image. | Très bon pour les pipelines orientés « assets », mais plus lourd à mettre en place pour juste lancer des conteneurs à heure fixe. |
| Maintenabilité | Standard du marché, grosse communauté, DAG = un fichier Python généré par `render_dag`. Mode `standalone` suffisant en local. | Moins répandu, concepts propres à apprendre (assets, ops, resources). |
| Déploiement GitOps | git-sync lit le dépôt `deployments` : la CI ne se connecte jamais à Airflow. | Possible aussi (code locations), mais moins documenté. |

Choix : Airflow. Grâce au découpage, passer à Dagster ou Prefect demanderait surtout de réécrire `render_dag` et le lecteur du dépôt `deployments` : le manifeste et les images ne changent pas.

## Choix techniques

- **Image épinglée par digest** (`@sha256:…`) dans le DAG, et taguée par SHA sur GHCR : un tag peut être réécrit, pas un digest. On sait exactement quel code tourne.
- **GitOps en mode pull** : la CI pousse le DAG dans `deployments` avec une deploy key limitée à ce dépôt ; Airflow le récupère avec git-sync. Airflow n'a pas besoin d'être joignable depuis internet, et Git garde l'historique de tous les déploiements.
- **Validation du manifeste** contre `schema/kraken.schema.json` dès la PR, en plus des bornes du cron. Un manifeste invalide bloque le merge.
- **Rollback = `git revert`** dans le dépôt de job, par PR. Le manifeste reste la source de vérité ; un revert dans `deployments` serait écrasé au prochain déploiement.
- **dev puis prod** : `deploy-prod` attend l'approbation d'un autre membre (environnement GitHub `prod`), et la clé de prod n'est donnée au job qu'après l'approbation.

## Modèle de collaboration

Groupe : UserWhoCode (hôte des dépôts), ArthurMns, C4rpz.

- Toute modification passe par une branche et une PR, sur `kraken`, `deployments` et les dépôts de jobs. `main` est protégée par un ruleset : CI verte obligatoire et 1 review d'un autre membre. L'auteur ne peut pas approuver sa propre PR.
- Seule la deploy key de la CI peut pousser directement sur `deployments/main` (bypass du ruleset) ; les humains passent par PR.
- L'hôte fusionne, un autre membre approuve le déploiement en `prod`. Celui qui lance le run ne peut pas approuver son propre déploiement.
- Les deux seuls gestes humains sont donc des contrôles (review, approbation prod), pas des étapes de fabrication.

## Sources

- GitHub Actions, réutiliser des workflows : https://docs.github.com/actions/using-workflows/reusing-workflows
- GitHub, environnements et reviewers : https://docs.github.com/actions/deployment/targeting-different-environments/using-environments-for-deployment
- GitLab CI, `include` : https://docs.gitlab.com/ee/ci/yaml/includes.html
- Airflow, DockerOperator : https://airflow.apache.org/docs/apache-airflow-providers-docker/stable/
- Dagster, concepts : https://docs.dagster.io/concepts
- git-sync : https://github.com/kubernetes/git-sync
- Cours du module (jours 1 à 4) et Labs 0 à 4.
