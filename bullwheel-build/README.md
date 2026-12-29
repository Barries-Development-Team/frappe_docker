# Bullwheel builds

Builds the `lukecart/bullwheel` production image with a pinned Frappe version, and renders the
production compose file.

- Upgrading Frappe: [Frappe Upgrades](https://github.com/Barries-Development-Team/Bullwheel/blob/main/docs/FRAPPE_UPGRADE_STABILITY.md)
- Setting up a new production host, including `gitops/`: [Production Setup](https://github.com/Barries-Development-Team/Bullwheel/blob/main/docs/PRODUCTION_SETUP.md)

| File                      | Purpose                                                      |
| ------------------------- | ------------------------------------------------------------ |
| `versions.env`            | The pinned Frappe version and the image name                 |
| `build.sh`                | Builds, checks and tags the image. Pushes only with `--push` |
| `render-compose.sh`       | Renders `gitops/bullwheel.yaml`                              |
| `compose.production.yaml` | Production settings that differ from upstream                |

`gitops/` is not part of this repo, because it holds secrets. It is a separate local git repo with
`apps.json` (the apps and their versions), `bullwheel.env` and `bullwheel.yaml`.

## Normal release

1. Tag the Bullwheel release, for example `v1.3.0`, and set that tag in `gitops/apps.json`.
2. Run `bullwheel-build/build.sh` and test the image.
3. Run the push commands it prints. Don't run `build.sh --push` at this point: it would build again and
   push an image you haven't tested.
4. Deploy (see below).

For a Frappe upgrade, change `FRAPPE_VERSION` in `versions.env` first, and push it to `main`. Bullwheel's
GitHub tests read it from there.

## When to render the compose file

Run `bullwheel-build/render-compose.sh` after changing `bullwheel.env` or `compose.production.yaml`, or
after merging upstream. If the file changes, commit it in `gitops` and deploy it
together with an image built from the same commit.

Production needs these two files, in this layout:

```text
bullwheel.yaml
resources/nginx-proxy/proxy.conf
```

nginx-proxy won't start without `proxy.conf`. Copy it again if an upstream merge changes it.

## Deploy

On the production host, outside working hours, from the folder with `bullwheel.yaml`:

```bash
docker compose -p bullwheel -f bullwheel.yaml stop frontend scheduler queue-short queue-long
docker compose -p bullwheel -f bullwheel.yaml exec backend bench --site all backup --with-files
# Copy the backup and site_config.json off the machine, then:
docker compose -p bullwheel -f bullwheel.yaml pull
docker compose -p bullwheel -f bullwheel.yaml run --rm backend bench --site all migrate
docker compose -p bullwheel -f bullwheel.yaml up -d
```

Run `up -d` only if the migration succeeded.

## Roll back

1. If the bad deploy also changed `bullwheel.yaml`, put the previous version of that file back.
2. Set the previous image tag:
   `sed -i 's#lukecart/bullwheel:[^ ]*#lukecart/bullwheel:<tag>#' bullwheel.yaml`
3. Run `docker compose -p bullwheel -f bullwheel.yaml up -d`.
4. If the deploy migrated the database, restore the backup taken before it. Data entered since is lost.

Images up to 1.2.10 need the compose file from before the December 2026 upstream merge.
