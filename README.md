# AURIX — Gold Scalping Terminal

A single-page live scanner for XAUUSD and BTCUSD: six timeframes, entry, stop and targets, sound alerts and a practice (paper) trading account.

- Prices come from public Binance market data; gold is shifted to live spot gold.
- It never places trades and holds no account details.
- Signals are probabilities, not financial advice.

## Strategies

**Trend Dip (default).** Judged once per closed 15-minute candle, only between 07:00 and 21:00 UTC (London and New York hours). Trades only in the direction of the 1-hour trend (EMA50 vs EMA200). Fires when the previous 15M candle closed more than 2.5 standard deviations outside the 20-bar Bollinger band against that trend, with RSI(14) below 35 for a buy or above 65 for a sell, and the candle that just closed is back inside the band. Stop 2.5 × 15M ATR; half closes at 0.5R, the rest at the band middle; anything still open after 6 hours closes at market.

Tested on 120 days of Binance XAUUSDT 1-minute candles (23 Aug – 21 Dec 2026) with a $0.30 spread per trade: 35 trades, 74% won, +0.24R a trade, profit factor 2.1, worst drawdown 3.0R. Without the hours rule the same setup took 81 trades, won 62% and averaged +0.10R; in Asia hours alone it broke even. Across 36 nearby parameter settings, all 36 were profitable inside the hours and 3 outside. The sample is small (about one signal every three days, only 7 trades in the unseen last 30%), and most trades were sells because gold fell, so expect a lower win rate live. In the app's own 90-day replay: 29 trades, 69% won, +0.19R a trade.

**Signal timeframes.** The same idea was tested on 1M, 5M, 15M and 30M signal candles over every parameter combination. No 1M or 5M version stayed profitable on unseen data (spread and noise are too large against the small moves); 30M was marginal; 15M was the only timeframe where most versions worked.

**Trend pullback, Momentum strict / balanced / loose.** The earlier modes, kept for comparison: 50–53% wins and −0.03R to +0.03R a trade over the same 120 days. A Fibonacci pullback and a liquidity-sweep reversal were also tried and rejected (good in training, about zero on unseen data). Nothing held up on BTC.

## Live feed

Prices come from Binance public market data, tried at several addresses with an 8-second limit each. If none answers, the app shows demo data with the reason, switches signals off, and retries every 5 seconds until the feed is back. The app must be opened from a web address (GitHub Pages); opened as a local file or inside a preview window, live data is blocked. TradingView offers no data feed for web pages, so its live chart is embedded for viewing (TradingView tab) while signals use the Binance feed shifted to spot gold.

**Matching TradingView / broker prices.** Binance's XAUUSDT market trades a few dollars above spot. With Auto on, every 3 seconds the app reads the spot gold index behind that market (quoted in USDT), multiplies it by the USDT/USD rate (Kraken, Coinbase as backup) to get spot XAU/USD, and shifts all prices and levels by the middle value of the last 15 readings. Side by side with OANDA:XAUUSD on TradingView this stayed within about $0.10. The older method (a public quote updated every 30 seconds) was off by $1–3 and is now only a fallback. Brokers differ from each other by a few cents to dimes; typing your broker's price into "Broker price" pins the shift to it.

The in-app Backtest replays any mode on 14–90 days of fresh 1-minute candles. Past results do not predict future ones.
