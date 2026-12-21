# AURIX — Gold Scalping Terminal

A single-page live scanner for XAUUSD and BTCUSD: six timeframes, entry, stop and targets, sound alerts and a practice (paper) trading account.

- Prices come from public Binance market data; gold is shifted to live spot gold.
- It never places trades and holds no account details.
- Signals are probabilities, not financial advice.

## Strategies

**Trend Dip (default).** Judged once per closed 15-minute candle, only between 07:00 and 21:00 UTC (London and New York hours). The 1-hour and 4-hour trends (EMA50 vs EMA200) must agree, and it trades only in that direction. Fires when the previous 15M candle closed more than 2.0 standard deviations outside the 20-bar Bollinger band against the trend, with RSI(14) below 40 for a buy or above 60 for a sell, and the candle that just closed is back inside the band. Stop 2.5 × 15M ATR; half closes at 0.5R (TP1); after TP1 the rest follows the price on a trailing stop 2 × 15M ATR behind the best price; anything still open after 12 hours closes at market.

Tested on 150 days of Binance XAUUSDT 1-minute candles (24 Jul – 21 Dec 2026) with a $0.30 spread per trade: 61 trades, 80% won, +0.29R a trade, profit factor 2.55, worst drawdown 1.4R; on the unseen last 36 days 19 trades, 79% won, +0.20R. With a fixed second target instead of the trailing stop the same entries won 75% at +0.24R. The average win is 0.60R against an average loss of 0.96R, so it needs to win more than about 62% of the time. The 4H rule improved all 15 settings tried, and the same setup against the 4H trend lost in 13 of 15. Caution: gold fell throughout the period, so 56 of the 60 trades were sells; behaviour in a rising market is untested.

**Key levels and structure (display only).** The app shows today's, the previous day's, the Asia session's and the previous week's highs and lows, and each timeframe's state (trend, pullback, deep pullback, reversing) against its EMA21/50/200. Trading reversals at those levels (1,074 versions) and pullback entries on 5M–1H (246 versions) were tested and did not hold up, so they do not fire signals.

**Signal timeframes.** The same idea was tested on 1M, 5M, 15M and 30M signal candles over every parameter combination. No 1M or 5M version stayed profitable on unseen data; 30M was marginal; 15M was the only timeframe where most versions worked.

**Trend pullback, Momentum strict / balanced / loose.** The earlier modes, kept for comparison: 50–53% wins and −0.03R to +0.03R a trade over the same 120 days. A Fibonacci pullback and a liquidity-sweep reversal were also tried and rejected (good in training, about zero on unseen data). Nothing held up on BTC.

## Practice account (auto trade book)

Practice money only; no order is ever sent to a broker. Every signal is booked at the lot size the Risk % allows (or at the 0.01 minimum lot with the real risk shown), half is closed at TP1 and the rest by the trailing stop, the stop or the time limit. The book records entry, exit, result in R and dollars and the time held, shows profit factor, average R, worst drawdown and the current streak, and can be copied as CSV. A daily loss guard stops booking after two losing trades in a UTC day. Open trades survive a page reload but are only tracked while the page is open.

Fast 1M and 5M scalping entries were tested with the same trend and hours rules (404 versions) and did not hold up, so there is no faster mode.

## Live feed

Prices come from Binance public market data, tried at several addresses with an 8-second limit each. If none answers, the app shows demo data with the reason, switches signals off, and retries every 5 seconds until the feed is back. The app must be opened from a web address (GitHub Pages); opened as a local file or inside a preview window, live data is blocked. TradingView offers no data feed for web pages, so its live chart is embedded for viewing (TradingView tab) while signals use the Binance feed shifted to spot gold.

**Matching TradingView / broker prices.** Binance's XAUUSDT market trades a few dollars above spot. With Auto on, every 3 seconds the app reads the spot gold index behind that market (quoted in USDT), multiplies it by the USDT/USD rate (Kraken, Coinbase as backup) to get spot XAU/USD, and shifts all prices and levels by the middle value of the last 15 readings. Side by side with OANDA:XAUUSD on TradingView this stayed within about $0.10. The older method (a public quote updated every 30 seconds) was off by $1–3 and is now only a fallback. Brokers differ from each other by a few cents to dimes; typing your broker's price into "Broker price" pins the shift to it.

The in-app Backtest replays any mode on 14–90 days of fresh 1-minute candles. Past results do not predict future ones.
