---
layout: default
title: make
parent: Tools
nav_order: 3
---

# make

Run make targets and return results. This runs the project's own `Makefile` —
it is not a shell.

## Usage

```
@make [target="<target>"] [args=["..."]] [directory="<dir>"]
```

## Examples

- `@make` - Run default target
- `@make target="test"` - Run make test
- `@make target="build"` - Run make build
- `@make target="test" args=["-j4"]` - Run with options
- `@make target="build" args=["-j4", "VERBOSE=1"]` - Build with 4 jobs and verbose
- `@make directory="./subproject"` - Run in subdirectory
- `@make target="clean" args=["all"]` - Clean and rebuild

## Parameters

| Parameter   | Type     | Description                                                      |
| ----------- | -------- | ---------------------------------------------------------------- |
| `target`    | string   | Make target to run (e.g., "test", "build", "clean")              |
| `args`      | array    | Safe make flags only (e.g., ["-j4", "VERBOSE=1"])                |
| `directory` | string   | Directory to run make in (default: current working directory)    |

## Output

Returns make command output with exit code and status:
- Exit code 0 indicates success
- Exit code non-zero indicates failure
- Output includes stdout and stderr

## Allowed `args`

Only flags that control parallelism and verbosity, plus plain variable
assignments, are accepted:

| Argument | Meaning |
| --- | --- |
| `-j`, `-j<N>`, `--jobs=<N>` | Parallel jobs |
| `-s`, `--silent`, `--quiet` | Silent mode |
| `-n`, `--dry-run`, `--just-print` | Print commands without running them |
| `-k`, `--keep-going` | Continue after an error |
| `-B`, `--always-make` | Unconditionally make all targets |
| `-w`, `--print-directory`, `--no-print-directory` | Directory messages |
| `-O`, `-Otarget`, `-Oline`, `-Orecurse`, `-Onone`, `--output-sync=...` | Output synchronization |
| `--no-builtin-rules`, `--no-builtin-variables` | Disable built-in rules and variables |
| `VAR=value` | Variable assignment (no `$` or backtick) |

## Notes

{: .info }
> - Requires make to be installed and available in PATH
> - Directory must be within the session's allowed paths
> - Common targets: build, test, clean, install, all
> - Use args for make options like -j (jobs), -n (dry-run), VERBOSE=1

{: .warning }
> **`make` is not a shell.** These arguments are rejected with a `Security:`
> error before the job starts, because each one lets make load another
> makefile, change directory, or define a recipe inline — which would turn
> the tool into an arbitrary command runner:
>
> - `--eval`, `-E` (evaluate makefile syntax inline)
> - `-f`, `-f<file>`, `--file`, `--makefile` (use another makefile)
> - `-C`, `--directory` (change directory)
> - `-I`, `--include-dir` (add an include directory)
> - `-o`, `--old-file`, `-W`, `--what-if`, `-t`, `--touch`, `-$`
> - A `target` that starts with `-` or contains characters other than
>   letters, digits, `_`, `.`, `/`, `:`, `+`, `-`
> - A variable assignment whose value contains `$` or a backtick, since
>   `make X='$(shell cmd)'` would execute a command
>
> If a command has to run, add it as a recipe in the project's `Makefile`,
> not in `args`. Use `directory=` to run in a subdirectory instead of `-C`.
> The Makefile modification-time check (Makefile edited after the last user
> message blocks the run) still applies on top of these rules.

