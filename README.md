# SimRecipes

An iOS app and API for Fujifilm film simulation recipes. Create your own recipes, find recipes from other photographers, and keep them available offline.

![A quiet stone street at blue hour with warm window light](backend/public/images/example-street.jpg)

> [!NOTE]
> SimRecipes is in development and has no public release yet. The first version targets the Fujifilm X-S20. Writing recipes to the camera over USB-C is experimental and has not been fully validated on real hardware.

## Features

- Browse, search, and filter public recipes without an account
- Create private recipes and publish them to the community
- Personal library and collections that work offline
- Approximate preview of a recipe on example photos
- Recipe import from a photo with on-device text recognition
- On-device JPEG editing with batch adjustments
- Share cards and `.simrecipe` files
- REST API and an [MCP server](docs/MCP.md) for AI assistants

Published recipes cannot be edited; changes create a new copy. Sign in with Apple is required to create, save, or publish recipes.

## Repository structure

| Path | Content |
| --- | --- |
| [`ios/`](ios/README.md) | iOS 17+ app built with Swift, SwiftUI, and SwiftData |
| [`backend/`](backend/README.md) | Laravel REST API and landing page, with PostgreSQL and Redis |
| [`docker/`](docker/README.md) | Docker image and Compose stack for local use and deployment |
| [`docs/`](docs) | Architecture, API, camera research, and operations |

## Getting started

Start the API with Docker:

```sh
git clone https://github.com/marcel-breuer/sim-recipes.git
cd sim-recipes
cp docker/.env.example docker/.env
```

Replace the placeholder secrets in `docker/.env`, then run:

```sh
docker compose --project-directory . --env-file docker/.env -f docker/docker-compose.yml up -d --build
docker compose --project-directory . --env-file docker/.env -f docker/docker-compose.yml exec api php artisan db:seed --force
```

The API listens on port `8080` inside the container. The [Docker guide](docker/README.md) explains how to reach it from your computer.

For the app, open `ios/SimRecipes.xcodeproj` in Xcode and run the `SimRecipes` scheme.

## Documentation

- [Product specification](PROJECT_SPEC.md) and [roadmap](docs/ROADMAP.md)
- [Architecture](docs/ARCHITECTURE.md) and [database](docs/DATABASE.md)
- [REST API](docs/API.md) and [OpenAPI contract](docs/openapi.json)
- [Development conventions](docs/DEVELOPMENT.md)
- [Image handling and privacy](docs/IMAGE_HANDLING.md)
- [Release validation and known limitations](docs/RELEASE_VALIDATION.md)

## License

SimRecipes is available under the [MIT license](LICENSE). The bundled `ui-polish` agent skill has its own [CC BY 4.0 license](.agents/skills/ui-polish/LICENSE). The example photo is documented in [Example photography](docs/EXAMPLE_PHOTOS.md).

SimRecipes is not affiliated with FUJIFILM Corporation.
