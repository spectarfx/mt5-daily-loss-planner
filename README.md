# MT5 Daily Loss Planner

A free, open-source indicator for MetaTrader 5 that shows where your **daily loss limit** is reached and how much room is left today, counting closed and floating P/L. Useful for prop firm challenges and funded accounts with a daily drawdown rule.

Single file: [`SpectarDailyLossPlanner.mq5`](SpectarDailyLossPlanner.mq5). Information only: it never opens, modifies or closes trades. No DLLs, no web requests.

## What it shows

- The day's reference (balance or equity) recorded at the daily reset, broker **server** time (hour and minute you set).
- Your daily loss limit, in money or percent of the reference.
- The **breach level**: the equity at which the limit is reached.
- Current equity and the **room left** in money.
- A warning when the share of the limit you choose is used (80 % by default), with an optional pop-up alert once per day.

## Installation

1. In MetaTrader 5, open **File > Open Data Folder** and go to `MQL5\Indicators\`.
2. Copy `SpectarDailyLossPlanner.mq5` there, open it in MetaEditor and press **Compile** (F7).
3. Drag the indicator onto a chart and set the inputs to your own rules.

## Inputs

| Input | Meaning |
|---|---|
| Limit entered as | Money or percent |
| Limit value | Your daily loss limit |
| Day's reference | Balance or equity at the reset |
| Daily reset hour / minute | Broker server time |
| Warn at % of limit | Default 80 |
| Pop-up alert | Once per day |

## Limitations

- It shows numbers; it does not stop trading. For a lock that closes positions at the limit, see Daily Loss Lock below.
- Firms and brokers measure the daily loss differently (balance vs equity, reset time). Set the inputs to your own rules.

## License

MIT. See [LICENSE](LICENSE).

## More free MT5 tools

- [MT5 Daily Loss Lock (Lite)](https://github.com/spectarfx/mt5-daily-loss-lock-lite) - locks the trading day at your daily loss limit
- [MT5 Daily Loss Planner](https://github.com/spectarfx/mt5-daily-loss-planner) - breach level and room left today
- [MT5 Prop Challenge Dashboard](https://github.com/spectarfx/mt5-prop-challenge-dashboard) - daily loss, floor, target and trading days in one panel
- [MT5 Gold Lot Size From Stop](https://github.com/spectarfx/mt5-gold-lot-size-from-stop) - lot size from your cash risk and stop distance

Free web calculators and guides: https://spectarfx.com/gh

Trading involves high risk of loss. These are tools, not signals or advice.
