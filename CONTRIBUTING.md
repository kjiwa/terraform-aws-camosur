# Contributing

## Setup and checks

```sh
terraform init -backend=false
terraform test
terraform -chdir=examples/minimal init -backend=false
terraform -chdir=examples/minimal validate
pip install -r requirements-dev.txt && pytest
pre-commit run --all-files
```

Shell scripts are POSIX `sh` (`shellcheck -s sh`). A bug fix should include a test for the defect class, not only the reported instance.

## Scope

`terraform-aws-camosur` is a single-maintainer module. Bug reports and focused fixes are welcome; open an issue before proposing a new feature or architectural change.
