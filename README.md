# minecraft-skin

HydCraft's self-hosted Minecraft skin rendering service. It preserves the
existing mc-heads-compatible public routes while using NMSR and Mojang's
official services instead of requesting `mc-heads.net`.

- `GET /head/:player`: 180 x 180 isometric head render.
- `GET /body/:player`: isometric full-body render with a height of 432.
- `GET /avatar/:player`: 180 x 180 flat face render with the hat layer.
- `GET /skin/:player`: original skin PNG.

`player` accepts a Minecraft username, UUID, or texture ID. Invalid or unresolved
identifiers fall back to the default Steve skin so image consumers always receive
a usable PNG.

## Production architecture

```text
Client -> EdgeOne -> Self-hosted Nginx -> Adapter -> NMSR -> Mojang
                                               Docker network
```

The Adapter is the stable public compatibility layer. It owns route
translation, CORS, cache headers, and `/avatar` generation. NMSR only resolves
player data and renders skins. Both services run in one Docker Compose project;
NMSR does not expose a host port.

## Repository and deployment model

GitHub is the only source repository. CNB is the synchronized mirror, build
environment, and Docker artifact registry.

```text
GitHub main push -> GitHub Actions sync -> CNB
GitHub manual Deploy -> sync -> CNB API trigger -> build images -> SSH deploy
CNB web trigger -> build images -> SSH deploy
```

CNB compiles the pinned NMSR revision and publishes two immutable images tagged
with the commit SHA. The production host only authenticates to the registry,
pulls images, and runs them; it never builds Rust, Node.js, or Docker images.

## Project layout

```text
src/worker.js                    # Legacy Cloudflare Worker kept for rollback
deploy/adapter/                  # Maintained Node.js HTTP compatibility adapter
deploy/nmsr/                     # Pinned NMSR revision and CI-only Dockerfile
deploy/compose.prod.yaml         # Production runtime definition; no build key
.cnb/                            # CNB image build and SSH deployment pipeline
.github/workflows/ci.yml         # CI and GitHub-to-CNB synchronization
.github/workflows/deploy.yml     # Manual GitHub trigger for CNB deployment
```

## Local validation

```powershell
pnpm install --frozen-lockfile
pnpm check
docker compose `
  --env-file deploy/.env.example `
  --env-file deploy/images.env.example `
  -f deploy/compose.prod.yaml config -q
```

The Compose file intentionally cannot build images. Image creation is reserved
for CNB, so `docker compose up --build` is not a valid production deployment
method.

## First-time production host setup

Register the service with the host release manager at `/opt/deploy`. Keep
the registry pull token in `/www/wwwroot/minecraft-skin/shared/.env` with mode
600, owned by the deployment account. The release manager assigns Compose
projects `minecraft-skin` and `minecraft-skin-green` to loopback ports 18080
and 28080. Nginx routes to the green port when `current/.green` exists and
to the blue port otherwise. Keep both ports private.

## Required configuration

### GitHub Actions

Repository variable:

```text
CNB_REPOSITORY_SLUG=HydCraft/minecraft-skin
```

Repository secrets:

```text
CNB_TOKEN=<CNB token with Git push permission for HydCraft/minecraft-skin>
CNB_API_TOKEN=<CNB token that can start builds>
```

### CNB KeyStore repository

Copy [`.cnb/examples/minecraft-skin-deploy.example.yml`](.cnb/examples/minecraft-skin-deploy.example.yml)
to `HydCraft/hydcraft-secrets` as `minecraft-skin-deploy.yml`, then replace
every placeholder. The template defines the allowed repository, branches,
events, and all SSH deployment settings.

Do not place `CNB_DOCKER_PULL_TOKEN` in CNB KeyStore. It belongs only in the
production host's `/www/wwwroot/minecraft-skin/shared/.env`, where Docker consumes it.

## Deployment entry points

1. **GitHub Actions:** Run the `Deploy` workflow manually. It synchronizes
   `main` to CNB and invokes the `api_trigger_deploy` event.
2. **CNB:** Open `HydCraft/minecraft-skin`, select `web_trigger_deploy`, and
   start it manually. This is useful when GitHub is unavailable.

Both paths execute the same CNB pipeline and deploy the same immutable image
tag. Each release contains its own `images.env`. The candidate must pass
both the adapter health check and real PNG rendering before receiving traffic.

## Rollback

As the deployment account, choose a previously healthy release with its
images available locally. The release manager checks it before switching.

```bash
/opt/deploy/bin/deploy status minecraft-skin
/opt/deploy/bin/deploy rollback minecraft-skin "$RELEASE_ID"
```

The two Compose projects have separate named cache volumes. Keep the volumes
and rollback images when cleaning up unused containers.
