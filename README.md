# Visitor Simulator

Visitor Simulator sends simulated visitors to your website in a real browser. Each visitor has a goal ("find the return policy", "add a size M jacket to the cart"), its own habits, language and device, and tries to reach the goal the way a person would. You get every step with a screenshot, where the visitor got stuck, the problems it ran into with advice, and accessibility checks of the pages it opened.

Use it from an AI assistant (MCP), from your code (REST API), or in CI (the GitHub Action in this repository). It is part of [Insite AI](https://insiteai.app/VisitorSimulator) by [Insite Labs](https://insitelabs.ai).

## Before you start

1. Sign in to the [Insite AI portal](https://app.insiteai.app).
2. Connect a site: add it in the portal and verify that you own it (DNS record, meta tag or file), or link it by signing in from the Visitor Simulator app on Wix or the Insite AI app on Shopify. Visitor Simulator tests only sites whose owner it knows.
3. A new account gets 3 free visits. More visits: the Pro plan or visit packs on the portal's Plan and visits page.

Each visitor in a test spends one visit.

## Use it from an AI assistant (MCP)

Server address: `https://vs-api.insiteai.app/mcp` (Streamable HTTP). Sign-in is OAuth: the assistant opens the portal, you choose the sites it may use and whether it may start tests. You can disconnect it any time on the API keys page, Connected apps.

| Client | How to add |
|---|---|
| Claude (claude.ai, desktop) | Settings, Connectors, Add custom connector, paste the address, Connect |
| Claude Code | `claude mcp add --transport http visitor-simulator https://vs-api.insiteai.app/mcp`, then `/mcp`, Authenticate |
| ChatGPT | Settings, Apps & Connectors, Advanced settings, Developer mode, Create; the address, authentication OAuth |
| VS Code | `.vscode/mcp.json`: `{"servers": {"visitor-simulator": {"type": "http", "url": "https://vs-api.insiteai.app/mcp"}}}` |
| Cursor | `.cursor/mcp.json`: `{"mcpServers": {"visitor-simulator": {"url": "https://vs-api.insiteai.app/mcp"}}}` |
| Lovable, Base44 and other builders | Add a custom MCP server with the address above |

A client without OAuth can send an API key instead: header `Authorization: Bearer vsk_...` (create the key on the portal's API keys page).

Things to ask:

- "List my Visitor Simulator sites and summarize the latest test."
- "Run a quick test on my site: can a visitor find the return policy?"
- "Why did the last test fail? Show me the step where the visitor got stuck."
- "Run the checkout suite and tell me whether it passed."

Before a tool spends visits, the assistant shows what will run and asks you to confirm.

## Run tests and suites in CI (GitHub Action)

The action runs either a **suite** or one **test** and fails the step when it does not pass.

- A suite is a set of tests with a pass rule each (for example: at least 80% of the visitors reach the goal, average ease at least 5). Suites come with Pro. Make them in the Visitor Simulator app (Suites tab), then run them from a workflow:

```yaml
- uses: insitelabs-ai/visitor-simulator@v1
  with:
    api-key: ${{ secrets.VS_API_KEY }}
    site-id: ${{ vars.VS_SITE_ID }}
    suite-id: ${{ vars.VS_SUITE_ID }}
```

- A test works on every plan. Run a test once in the app, through the API or from your assistant, then run it again from a workflow with the same goal, visitors, device and start page. It passes when every visitor reaches the goal, or as many as `min-reached`:

```yaml
- uses: insitelabs-ai/visitor-simulator@v1
  with:
    api-key: ${{ secrets.VS_API_KEY }}
    site-id: ${{ vars.VS_SITE_ID }}
    test-id: ${{ vars.VS_TEST_ID }}
```

The step writes a job summary with the result of every test or visitor and the report link; the result, or why the step could not run, also shows in the run's annotations.

| Input | Required | Default | |
|---|---|---|---|
| `api-key` | yes | | API key with "Read and start tests" access |
| `site-id` | yes | | Site id (the address of the site's page in the portal, or `GET /v1/sites`) |
| `suite-id` | one of the two | | Suite id (`GET /v1/sites/{siteId}/suites`) |
| `test-id` | one of the two | | A finished test to run again (`GET /v1/sites/{siteId}/tests`, or the id in the test's report address) |
| `min-reached` | no | all visitors | With `test-id`: how many visitors must reach the goal |
| `timeout-minutes` | no | `30` | How long to wait for the verdict |
| `pr-comment` | no | `false` | Post the result as a pull request comment (needs `pull-requests: write`) |
| `api-url` | no | `https://vs-api.insiteai.app` | |

Outputs: `passed`, `verdict` (`passed`, `failed` or `incomplete`), `run-id` (the suite run, or the new test), `report-url`.

Examples: [a suite after a production deployment](examples/after-deploy.yml), [a test after a production deployment](examples/test-after-deploy.yml), [on a pull request with a comment](examples/pull-request.yml). Tests run on the address of the site you verified. Each visitor spends one visit. A suite runs once at a time: a second start while it runs waits for the running one and spends nothing.

Other CI systems: [`scripts/run-suite.sh`](scripts/run-suite.sh) and [`scripts/run-test.sh`](scripts/run-test.sh) need bash, curl and jq. Exit code 0 passed, 1 not passed, 2 not run.

## REST API

Documentation and a console: [vs-api.insiteai.app/docs](https://vs-api.insiteai.app/docs). OpenAPI: `https://vs-api.insiteai.app/v1/openapi.json`.

```bash
curl -s https://vs-api.insiteai.app/v1/sites -H "Authorization: Bearer $VS_API_KEY"
```

Start a test, wait for it with `GET .../tests/{testId}?wait=30`, read each visit's steps and screenshots, run suites, set webhooks and schedules.

## Links

- [Privacy policy](https://insiteai.app/Legal?section=privacy) and [terms](https://insiteai.app/Legal?section=terms)
- Support: [support@insitelabs.ai](mailto:support@insitelabs.ai) or the Support page of the portal

The action and scripts in this repository are MIT licensed. The service itself is covered by the terms above.
