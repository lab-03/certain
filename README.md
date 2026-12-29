# Certain: The personal finance app for everyone

Certain is a self-hosted personal finance app. It is a fork of [Sure](https://github.com/we-promise/sure), which is itself a community fork of the archived Maybe Finance project.

This repository keeps the AGPLv3 license and the original copyright notices. Certain is not affiliated with or endorsed by Maybe Finance Inc. or the Sure project.

## What Certain is

Certain helps a household track accounts, transactions, budgets, investments, and net worth in one place. You can run it in a browser, connect supported data providers, and use the optional AI assistant with your own model credentials.

The live deployment of this fork is [https://certain.saddev.tech](https://certain.saddev.tech). Source, issues, and releases live at [https://github.com/lab-03/certain](https://github.com/lab-03/certain).

## Hosting Certain

Certain can be [self hosted with Docker](docs/hosting/docker.md). The same server can be used from a browser, the macOS desktop app, the mobile app, API clients, and LLM agents. See [clients](docs/clients.md) for an overview.

Set `PRODUCT_NAME` or `BRAND_NAME` only if you want to override the default Certain branding.

## Forking and Attribution

This repo is a fork of [Sure](https://github.com/we-promise/sure), which is a community fork of the archived [Maybe Finance](https://github.com/maybe-finance/maybe) repo.

You’re free to fork it under the AGPLv3 license.

To stay compliant and avoid trademark issues:

- Include the original [AGPLv3 license](LICENSE) and clearly state that your fork is based on Maybe Finance and Sure, and is **not affiliated with or endorsed by** Maybe Finance Inc.
- "Maybe" is a trademark of Maybe Finance Inc. and therefore, use of it is **not** allowed in forked repositories (or the logo).
- Keep Sure credited as the upstream project.

## Local Development Setup

**If you are trying to _self-host_ the app, [read this guide to get started](docs/hosting/docker.md).**

The instructions below are for developers working on this repository.

### Requirements

- See `.ruby-version` file for required Ruby version
- PostgreSQL >9.3 (latest stable version recommended)
- Redis > 5.4 (latest stable version recommended)

### Getting Started
```sh
git clone https://github.com/lab-03/certain.git
cd certain
cp .env.local.example .env.local
bin/setup
bin/dev

# Optionally, load demo data
rake demo_data:default
```

Visit http://localhost:3000 to view the app.

If you loaded the optional demo data, log in with these credentials:

- Email: `user@example.com`
- Password: `Password1!`

For further instructions, see the guides in `docs/`.

## License and Trademarks

Certain, Sure, and Maybe are distributed under an [AGPLv3 license](LICENSE).

- "Maybe" is a trademark of Maybe Finance, Inc.
- "Sure" refers to the upstream community fork at [we-promise/sure](https://github.com/we-promise/sure).
- "Certain" is the name of this fork.
