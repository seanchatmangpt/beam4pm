# code-alignment — beam4pm v26.11.17

Standing: PASS

## Identity
- Path: `/Users/sac/beam4pm`
- Branch at generation: main
- HEAD: 5eddbac11be4b092bde0470795bdf1c85b9bec33
- Tracked files: 6859
- Tracked docs markdown: 802

## Build manifests (tracked at the commit above)
- `mix.exs`
- `Makefile`
- `Justfile`
- `Dockerfile`
- `ggen.toml`
- `.tool-versions`
- `CLAUDE.md`
- `AGENTS.md`
- `README.md`

## Top-level layout (tracked file counts)
- `.`: 31
- `.github`: 23
- `.qme`: 1
- `.sa2a`: 1
- `bench`: 3
- `config`: 2
- `contracts`: 62
- `docs`: 809
- `evidence`: 3
- `examples`: 7
- `gleam`: 12
- `infra`: 8
- `lib`: 845
- `marketplace`: 5
- `native`: 27
- `notes`: 13
- `ontology`: 203
- `playground`: 2
- `priv`: 6
- `qualification`: 65
- `receipts`: 4367
- `research`: 72
- `schema`: 11
- `script`: 1
- `scripts`: 73
- `semantic`: 1
- `shapes`: 2
- `src`: 19
- `templates`: 2
- `test`: 181
- `vendor`: 2

## Prior doc waves
- `docs/jira/v26.10.1`
- `docs/jira/v26.11.12`
- `docs/jira/v26.11.16`

## Falsifiers
- Any tracked path above absent at HEAD, or a count differing from `git ls-files`.
- HEAD sha not equal to or an ancestor of the live HEAD.

## Acceptance
```bash
python3 ~/zcode-cli/scripts/docs_v261117.py validate /Users/sac/beam4pm
```
Expected: exit 0 and `PASS`.

## See Also
- `~/zcode-cli/scripts/docs_v261117.py`
