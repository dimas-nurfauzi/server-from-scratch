# Deploy and roll back

## Deploy a new version

Commit in `../invoicing-saas` (and/or `../invoicing-saas-web`), then:

```bash
make build          # image + frontend from each repo's HEAD, tagged by SHA
make backup         # a restore point right before the change
make deploy
```

`make deploy` ends with a smoke test through Caddy (`/readyz` must say
`UP`); a failed deploy stops there with the reason.

Database migrations (Flyway) run when the new app starts, and they only go
forward. That's why there's a backup right before.

## Roll back

```bash
ls build/                                   # earlier builds
cat build/latest.env                        # the current one
make deploy APP_VERSION=<old sha> WEB_VERSION=<old sha>
```

Old images stay on the server, so this takes seconds.

If the new version ran a migration the old version can't work with, a
rollback of the code isn't enough: restore the backup taken before the
deploy ([restore.md](restore.md)). Data written since is lost, so prefer
fixing forward when the change is small.
