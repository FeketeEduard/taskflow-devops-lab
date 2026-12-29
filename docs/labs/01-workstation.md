# Lab 01 - Workstation setup (OPS-101)

**Goal:** a Linux environment on your Windows laptop with every tool the labs use, and this repo on
your GitHub account with all its branches.

**Why Linux/WSL2?** Almost every server, container and CI runner you will touch runs Linux. Bash
scripts, file permissions, `ssh`, `curl | jq` pipelines - you want them to be muscle memory. WSL2 gives
you a real Ubuntu kernel inside Windows, with near-native speed.

---

## 1. WSL2 + Ubuntu (Windows side)

Open **PowerShell as Administrator**:

```powershell
wsl --install -d Ubuntu-24.04
```

Reboot if asked, open "Ubuntu 24.04" from the Start menu, create your Linux user.

Give WSL enough memory for a Kubernetes cluster + monitoring (you have 16 GB, give it 8). Create
`C:\Users\<you>\.wslconfig`:

```ini
[wsl2]
memory=8GB
processors=6
```

Then in PowerShell: `wsl --shutdown` and reopen Ubuntu.

> **Tip:** keep your code *inside* the Linux filesystem (`~/code/...`), not under `/mnt/c/...`.
> Cross-filesystem access is 5-10x slower and breaks file watchers.

## 2. Docker

Two options - pick one:

- **Docker Desktop** (easiest): install it on Windows, then *Settings -> Resources -> WSL integration*
  -> enable "Ubuntu-24.04". The `docker` command then works inside Ubuntu.
- **Docker Engine inside WSL** (closest to a real server, no license questions):
  ```bash
  curl -fsSL https://get.docker.com | sudo sh
  sudo usermod -aG docker "$USER"   # then close and reopen the terminal
  ```

Check: `docker run --rm hello-world`

## 3. Get the repo and install the toolbox

Unpack the zip **inside Ubuntu** with `unzip` (Windows Explorer would drop the executable bits of the
scripts):

```bash
sudo apt-get install -y unzip
mkdir -p ~/code && cd ~/code
cp /mnt/c/Users/<your-windows-user>/Downloads/taskflow-devops-lab.zip .
unzip taskflow-devops-lab.zip
cd taskflow-devops-lab
git status             # should say "nothing to commit, working tree clean"
git branch -a          # main + 10 feature/chore/... branches
bash scripts/bootstrap-wsl.sh
```

If `git status` lists many files as modified (`old mode 100755 / new mode 100644`), the executable bits
were lost: `git reset --hard` restores them from git.

Read the script before running it - it is short and commented. It installs:

| Tool | What it is for | How it is installed (and why) |
|---|---|---|
| kubectl | talk to any Kubernetes cluster | official binary + SHA-256 check |
| kind | Kubernetes-in-Docker on your laptop | pinned version + checksum (`scripts/ci/install-tools.sh`) |
| kustomize | patch YAML per environment | pinned + checksum |
| helm | install packaged apps (Prometheus stack) | official tarball + checksum |
| terraform | infrastructure as code | HashiCorp's signed apt repository |
| gcloud | Google Cloud CLI + GKE auth plugin | Google's signed apt repository |
| gh | GitHub from the terminal | GitHub's signed apt repository |
| trivy, hadolint, gitleaks, actionlint, kubeconform, tflint, k6, k9s | scanners, linters, load testing, a TUI for Kubernetes | pinned + checksum, **same versions as CI** |
| pre-commit, checkov, zizmor | git hooks, policy scanner, workflow scanner | `pipx` (each in its own virtualenv) |

**Why checksums and pinned versions?** In March 2026 attackers stole a release credential of a popular
security scanner and re-pointed its version tags to malware. Anyone who installed "latest" or used a
moving tag ran a credential stealer in their pipeline. A pinned version with a known SHA-256 cannot
change under you. You will see the same idea again in the workflows (actions pinned to commit SHAs).

Open a **new** terminal afterwards (PATH changed) and re-run the script once: everything should say `ok`.

## 4. Python environment

```bash
make install      # creates .venv and installs requirements-dev.txt with --require-hashes
source .venv/bin/activate
```

## 5. Git identity and GitHub

```bash
git config --global user.name  "Your Name"
git config --global user.email "you@example.com"   # the email of your GitHub account
gh auth login      # GitHub.com -> HTTPS -> login with a browser
```

Create the repository **public** (public repos get free GitHub Actions minutes, free CodeQL and free
dependency review - and it becomes a portfolio project):

```bash
gh repo create taskflow-devops-lab --public --source . --remote origin
git push -u origin main
git push origin --all       # pushes the 10 developer branches too
```

> The developer branches contain *fake* credentials and intentionally vulnerable code for the
> security challenges. That is fine in a public repo: the "secret" is not valid anywhere. But notice
> how scary it feels - that feeling is the point of lab 09.

Open the repo on GitHub and look at the **Actions** tab: the CD workflow already ran on your push. The
CI part should be green; the deploy jobs are *skipped* because GCP isn't configured yet. That is by
design (`if: vars.GCP_PROJECT_ID != ''`).

## 6. Pre-commit hooks

```bash
pre-commit install
pre-commit run --all-files
```

Now every `git commit` runs ruff, mypy, gitleaks, shellcheck, hadolint and actionlint on what you
changed. Try it: add `password = "hunter2"` to `app/main.py`, `git add`, `git commit` - gitleaks or
ruff should stop you. Then `git restore --staged app/main.py && git checkout app/main.py`.

## 7. Editor (VS Code)

Install VS Code on Windows with the **WSL** extension, then from Ubuntu: `code .`. Useful extensions:
Python, Ruff, YAML (Red Hat), Kubernetes, HashiCorp Terraform, GitHub Actions, Docker.

## Done when

- [ ] `docker run --rm hello-world` works inside Ubuntu
- [ ] `bash scripts/bootstrap-wsl.sh` reports everything `ok`
- [ ] `make ci` shows a scoreboard with (almost) only PASS
- [ ] your GitHub repo has `main` + 10 branches and a green CI run

## Check yourself

1. Why does `install-tools.sh` refuse to install when the checksum does not match, instead of warning?
2. What is the difference between `git push -u origin main` and `git push origin --all`?
3. Why keep the repo inside the WSL filesystem?
