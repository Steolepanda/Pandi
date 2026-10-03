# GitHub upload

For the first upload, prepare a fresh source snapshot from the current working
files, including uncommitted changes:

```sh
python3 Tools/prepare_github_upload.py
```

The default output is `build/github-upload/Pandi/`, a standalone Git repository
on `main` with one commit attributed to `Pandi Contributors` using the reserved
placeholder address `contributors@example.invalid`. It has no GitHub remote.
`build/github-upload/Pandi-source.zip` contains the same source files without
Git metadata. The tool does not upload anything or scan for secrets.

Ignored files, local signing settings, Xcode user state, and build output are
excluded. Original commit history is excluded because it can contain private
information even after the current files are cleaned. The original repository
and its history are kept locally. Publish from the prepared copy.

Inspect the copy and run its tests before uploading. To recreate the snapshot
after edits, choose an unused destination:

```sh
python3 Tools/prepare_github_upload.py --output build/github-upload/Pandi-next
```

## Publish the prepared copy

From `build/github-upload/Pandi`, either create a repository with GitHub CLI:

```sh
gh repo create Pandi --private --source=. --remote=origin --push
```

Choose `--public` instead of `--private` if you want a public repository.
Alternatively, create an empty repository on GitHub without an initial README,
license, or ignore file, then use its SSH URL:

```sh
git remote add origin git@github.com:YOUR_ACCOUNT/Pandi.git
git push -u origin main
```

Before future commits, set a GitHub noreply email if you want to associate them
with your account without revealing a personal email address. Review source
files and commit messages for personal details before pushing.
