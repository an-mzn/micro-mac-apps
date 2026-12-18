# Monetary usage and price sources

The compact card uses a provider's own monetary readings first. A credit amount
has a USD equivalent only when a public replacement rate exists. CLI token costs
are calculated from completed, recorded calls at their model's standard API rates.
Subscription API equivalents measure consumption, and actual invoices may differ.
Remaining allowance is a direct balance or funded less consumed amount where
available. For token-based subscription quotas, it is estimated from the same
current reset window's reported consumption and recent comparable cycles.
Unpriced models, unavailable data and ambiguous billing scopes suppress estimates.

## Sources and integration coverage

| Provider | Meter and monetary interpretation |
| --- | --- |
| [OpenAI / Codex](https://developers.openai.com/api/docs/pricing) | Recorded model, input, output, cache read/write and context tier; current quota and previous reset cycles estimate capacity. |
| [Claude](https://platform.claude.com/docs/en/about-claude/pricing) | Recorded model, input, output and cache usage; official standard and long-context rates, short cache-write rate where TTL is unrecorded. |
| [Antigravity](https://antigravity.google/docs/plans/) | Separate Gemini and third-party quota windows. Use completed locally recorded calls in the same profile's brain directory; API-key stores are excluded. Public API equivalents use the named model's rate. |
| [Gemini API](https://ai.google.dev/gemini-api/docs/pricing) | Recorded per-model input/output/cache tokens from Gemini CLI (API-key mode), OpenCode and Antigravity CLI, plus Hermes recorded monetary amounts when available. A total without an adequate breakdown leaves monetary usage unavailable. |
| [Cursor](https://cursor.com/en-US/pricing) | USD-cent billing buckets with explicit ceilings and reported included/bonus spend when supplied; Auto quota percentages have no demonstrated exchange rate. |
| [DeepSeek](https://api-docs.deepseek.com/quick_start/pricing/) | Provider-reported spend and balance, with currency conversion. API-key balance-only response leaves spend unavailable. Peak/off-peak charges are already reflected in billed spend. |
| [Apify](https://docs.apify.com/account/billing) | Provider reports cycle usage and optionally a USD ceiling. |
| [Devin](https://cognition.com/blog/new-self-serve-plans-for-devin) | Extra USD balance; included plan usage is a quota. |
| [Factory / Droid](https://docs.factory.com/pricing/individuals) | Extra USD-cent balance; included model quota is distinct. |
| [Kilo](https://kilo.ai/pricing) | USD credit balance. Top-ups mean the balance cannot establish prior spend. |
| [Venice](https://docs.venice.ai/) | USD wallet amount only; DIEM and bundled units have distinct funding semantics. |
| [Amp](https://ampcode.com/pricing) | Replenishing free USD balance. Its deficit is not accumulated spend. Agent and Orb quotas are separate. |
| [Kiro](https://kiro.dev/docs/billing/add-on-credits/) | Recorded credits at the published add-on replacement price. |
| [Qoder](https://docs.qoder.com/account/pricing) | Recorded credit counts at the documented add-on bundle price. |
| [GitHub Copilot](https://docs.github.com/en/billing/concepts/product-billing/github-copilot-billing) | Explicit AI credits at the published unit price. Legacy premium requests are separate. |
| [Ollama Cloud](https://ollama.com/pricing) | Reported USD usage when available; quota percentages remain native. |
| [Command Code](https://commandcode.ai/docs/resources/usage-limits) | Subscription usage values are provider-specific credit units. |
| [OpenCode Go](https://opencode.ai/docs/console/go) | Go-scoped recorded local call costs, or complete token breakdowns at the public Go model endpoint’s prices. Remaining allowance uses the matching cycle’s reported consumption fraction. Variable prices without recorded costs are omitted. |
| [Kimi](https://www.kimi.com/resources/kimi-k2-7-code-pricing) | Subscription usage and credits, distinct from per-token API pricing. |
| [GLM / Z.ai](https://docs.z.ai/) | Quota/credit pools with plan-dependent terms. |
| [Qwen / Qianwen](https://help.aliyun.com/en/model-studio/coding-plan) | Subscription request quotas; Model Studio API rates are separate. |
| [MiniMax](https://platform.minimax.io/subscribe/coding-plan) | Requests and usage quotas; API consumption is distinct. |
| [Mistral](https://docs.mistral.ai/inference/pricing) | Published model rates refresh automatically; a quota percentage alone cannot calculate monetary usage. |
| [Grok](https://docs.x.ai/) | Account quotas; subscription rate limits do not specify a monetary ceiling. |
| [Perplexity](https://docs.perplexity.ai/) | Reported search/research query counts and limits, distinct from API token billing. |
| [Higgsfield](https://higgsfield.ai/pricing), [Krea](https://www.krea.ai/pricing) | Creative plan credits and model-dependent consumption. |
| [MiMo](https://platform.xiaomimimo.com/) | Subscription quota counters. |
| Muse | Local provider-specific usage counters; no verified common currency conversion. |
| Local Ollama, LM Studio, oMLX | Local metrics; no hosted bill can be deduced from tokens. |
| Custom and manual | Explicit reported monetary spend in supported endpoint presets, otherwise native user-provided units. |

The app checks public pricing daily (every six hours it checks whether the
daily refresh is due). OpenAI, Anthropic, Google and Mistral official standard
tables take precedence over the [OpenRouter public model catalog](https://openrouter.ai/docs/api/api-reference/models/get-models).
Kiro, Qoder and GitHub published credit rates update independently. Refresh
failures retain prior verified rates, and Costs settings shows source timestamps.
No credentials, session content, or usage records are sent to public pricing sources.
