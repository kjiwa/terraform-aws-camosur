# Contributing

## Setup and checks

```sh
sh scripts/ci-terraform.sh
sh scripts/check-lock-hashes.sh examples/*/.terraform.lock.hcl
pip install -r requirements-dev.txt && pytest
pre-commit install
pre-commit run --all-files
```

`files/tests/test_camosur_contract.py` checks the module against camosur, including `camosur check` on the rendered fixture `files/tests/camosur.json`. It is skipped unless `camosur[bedrock]` is installed in the same environment.

The `terraform-docs-go` hook builds [terraform-docs](https://terraform-docs.io) at the pinned version with Go, which pre-commit installs itself. It rewrites the generated tables in `README.md`.

`pre-commit install` also installs a pre-push hook that scans the tree and history for private strings. Set `PRIVACY_DENYLIST_FILE` to a file with one fixed string per line (blank and `#` lines are ignored); the hook blocks a push when it is unset, when the file lists no string, or on a match. It needs pre-commit 4.4.0 or later.

Shell scripts are POSIX `sh` (`shellcheck -s sh`). A bug fix should include a test for the defect class, not only the reported instance.

## Scope

`terraform-aws-camosur` is a single-maintainer module. Bug reports and focused fixes are welcome; open an issue before proposing a new feature or architectural change.
