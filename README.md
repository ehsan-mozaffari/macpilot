# Mac Provisioner

MVP 01 manages Homebrew itself on a local Apple Silicon Mac. Open `Setup.command` in Finder or run it in Terminal from your checkout:

```bash
./Setup.command
```

Run Setup when you want to install or refresh the Ansible engine. It needs internet access and a regular user account. It reuses uv if available or downloads the official standalone installer. uv selects a managed Python 3.12 and installs Ansible Core 2.21.x, a compatible pair in the [Ansible support matrix](https://docs.ansible.com/projects/ansible/latest/reference_appendices/release_and_maintenance.html). Setup also installs the Galaxy dependency declared in `requirements.yml`. Existing installations can add it with `ansible-galaxy collection install -r requirements.yml`. The Homebrew role delegates updates to `community.general.homebrew`. Initial installation uses the upstream installer because the module requires an existing brew executable. The first run installs the tool. Later runs upgrade within the installed constraint.

Setup keeps its Ansible tools under `~/.local/share/mac-provisioner/` to coexist with other installations. It checks both CLI paths and versions, the checkout's configuration, and a local Ansible ping using the controller's Python. It opens an interactive Bash in the checkout with the selected PATH. Type `exit` to leave. Noninteractive invocation exits after validation. Setup adds the managed tool directory to the active zsh startup file (`~/.zshrc` by default). Each new interactive zsh terminal can run both commands from any directory. Setup adds the line once, and other installations remain on disk. Open a new tab after Setup finishes.

Pass the playbook filename or a relative or absolute path. Quote paths containing spaces. For example, substitute the actual path to your checkout:

```zsh
ansible --version
ansible-playbook "/path/to/mac-provisioner/site.yml"
```

## Preview and verify

From the repository directory, all profiles hide skipped task output by default. The final recap still counts skipped tasks. To show them with verbose details for one run:

```bash
ANSIBLE_DISPLAY_SKIPPED_HOSTS=true ansible-playbook site.yml -v
```

```bash
ansible-playbook site.yml --syntax-check
ansible-playbook site.yml
ansible-playbook site.yml -e profile=personal
ansible-playbook site.yml -e mode=verify
ansible-playbook site.yml --check
```

The default profile is `minimal` and the default mode is `plan`. Plan inspects local Homebrew and reports whether apply would install it, check upstream, or leave it as it is. Only an explicit `-e mode=apply` enables installation or update. The default profile requests the latest Homebrew, wget, jq and Rectangle. The personal profile inherits both. Edit the named resources in `profiles/`. Dictionaries merge recursively and lists replace. Every effective definition is validated before dispatch. Set `enabled: false` to skip a resource. The supported states for Homebrew itself are `present` and `latest`. A version, purge request, unknown provider or unsupported state fails validation.

Verify checks that `/opt/homebrew/bin/brew` is executable, reports a Homebrew version and returns exactly `/opt/homebrew` as its prefix. A missing installation fails verification. Check mode predicts a missing installation and verifies an existing one. It does not contact upstream to predict a new revision.

## Apply on a Mac you intend to provision

```bash
ansible-playbook site.yml -e profile=personal -e mode=apply
ansible-playbook site.yml -e mode=apply
```

On a clean Mac, either command downloads and runs the official installer as the logged-in user, then verifies the result. The temporary download is removed on success or failure. The installer runs noninteractively. If it needs administrator authentication, complete the interactive installation from [Homebrew](https://brew.sh/) and rerun the playbook. If prompted for Command Line Tools, finish Apple's installation first. Run the playbook as your regular user. [Homebrew installation prerequisites](https://docs.brew.sh/Installation)

With the supplied profiles, an existing Homebrew installation is verified and refreshed with `brew update`. Set its state to `present` to skip that refresh. Change reporting compares the Homebrew repository's Git revision before and after the update. A metadata-only refresh can report unchanged. Formulae and casks are managed separately as described below. [Homebrew manual](https://docs.brew.sh/Manpage)

## Acceptance checks

From the repository root with the project Ansible on PATH, run the preview commands above and these role-local tests:

```bash
ansible-playbook roles/homebrew/tests/profiles.yml -e mode=plan
ansible-playbook roles/homebrew/tests/profiles.yml -e profile=personal -e mode=plan
ansible-playbook roles/brew_packages/tests/templates.yml
ansible-playbook roles/brew_packages/tests/lifecycle.yml
ansible-playbook roles/homebrew/tests/negative.yml
ansible-playbook roles/homebrew/tests/disabled.yml -e @roles/homebrew/tests/disabled-vars.yml
ansible-playbook site.yml -e profile=unknown -e mode=plan
```

The profile tests assert the full merged map. The negative test expects four rejected definitions and one missing-executable failure, rescues each and checks its diagnostic. The disabled fixture uses verify mode and asserts the provider never ran. The last command must exit nonzero with a profile validation error. All these checks avoid installation and update. Verify succeeds when the requested versions and packages are already present. On a disposable Mac, run personal twice to check installation and idempotence. Run minimal twice to test update reporting against the revision available at each run.

Project-authored command tasks use the shell role. It accepts an argv list, an optional environment, a read-only flag and a change condition. Every invocation registers its own result in `shell_result`; copy a needed value before the next call. A nonzero exit fails the task.

Bootstrap and tool-management references: [uv installation](https://docs.astral.sh/uv/getting-started/installation/) and [uv tools](https://docs.astral.sh/uv/guides/tools/).

## Declarative formulae and casks

Define a package once under its manager. Use spaces for YAML indentation.

```yaml
resources:
  homebrew:
    provider: homebrew
    packages:
      wget: {}              # formula, latest
      jq: {}                # same defaults
  homebrew_cask:
    provider: homebrew_cask
    packages:
      rectangle:
        state: present
```

Entries under `homebrew.packages` default to formulae; entries under `homebrew_cask.packages` use `community.general.homebrew_cask`. Every omitted state defaults to `latest`, including group and top-level package states. The cask group is organizational; each application has its own state. The previous provider name `cask` is accepted for compatibility. Set `enabled: false` on the cask group to suspend all cask operations, including removal by omission. Set an explicit state on a package to override it. Disable the manager to suspend the entire package lifecycle, including removal by omission. A personal profile can override just one field:

```yaml
resources:
  homebrew:
    packages:
      wget:
        enabled: false
```

Earlier top-level formula/cask entries are still accepted. Use each package token only once across both layouts. Moving a declaration keeps its ownership record. Use the canonical unqualified formula or cask token as its ID. A personal override inherits the provider. Package states are `present`, `latest` and `absent`. The community modules implement lifecycle operations. Plans use their check mode and local Brew metadata. A subsequent metadata refresh can change the update decision.

A successful apply adopts each enabled, explicitly declared package, including an existing manual install. Omission from the **merged** profile then removes that owned package on the next apply. Switching profiles uses the same user-local ownership file, so review the removal plan before switching. An inherited minimal entry remains declared until explicitly overridden. Use `state: absent` for deliberate removal even of an untracked package. Use `enabled: false` to suspend management while preserving ownership. Unlisted, untracked packages are ignored. Homebrew itself is excluded from omission-based removal.

Ownership is saved after each successful package operation in `~/.local/share/mac-provisioner/packages/managed.json`. An exclusive directory lock rejects overlapping package applies. If a run is killed, confirm no apply is active before removing the empty `apply.lock` directory with rmdir. Rerun the same profile after interruption. Dependencies may block removal; resolve those dependencies and retry. Cask removal uses ordinary uninstall without zap.
