"""Valide le kraken.yml d'un dépôt de job contre schema/kraken.schema.json."""

import json
import sys
from pathlib import Path

import yaml
from jsonschema import Draft202012Validator

from render_dag import _check_schedule

SCHEMA = Path(__file__).resolve().parents[1] / "schema" / "kraken.schema.json"


def validate(manifest: object) -> list[str]:
    schema = json.loads(SCHEMA.read_text(encoding="utf-8"))
    errors = []
    for err in Draft202012Validator(schema).iter_errors(manifest):
        where = ".".join(str(p) for p in err.absolute_path) or "kraken.yml"
        errors.append(f"{where} : {err.message}")
    # Le schéma vérifie la forme du cron, ici on vérifie les bornes (heure 0-23, etc.).
    if not errors:
        try:
            _check_schedule(manifest["schedule"])
        except ValueError as err:
            errors.append(str(err))
    return errors


def main() -> None:
    path = Path(sys.argv[1] if len(sys.argv) > 1 else "kraken.yml")
    try:
        manifest = yaml.safe_load(path.read_text(encoding="utf-8"))
    except (OSError, yaml.YAMLError) as err:
        print(f"ERREUR : {err}", file=sys.stderr)
        sys.exit(1)
    errors = validate(manifest)
    if errors:
        for e in errors:
            print(f"ERREUR manifeste : {e}", file=sys.stderr)
        sys.exit(1)
    print(f"{path} valide")


if __name__ == "__main__":
    main()
