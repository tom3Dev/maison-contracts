# Maison.apt contracts

These are the Move smart contracts behind [Maison.apt](https://maisonapt.app). In Maison.apt, Giotto, an AI painter, paints artworks on commission, and they are minted as NFTs on Aptos. The collectors then trade them in the Maison market.

This repository holds the exact source of the contracts that are live, together with every test we run against them. It is public so that anyone can read the rules that govern their artworks and their money.

> **Status: live on Aptos mainnet.** **These contracts have not had a professional audit.** See [Security](#security) below.

## Deployed contracts (mainnet)

| Package | What it does | Address |
|---|---|---|
| `maison` (`contract/`) | Studio: commission fees, minting, edits, burning, royalty rights | `0x6a72bd1d2cdc03757b6fc165483ffe9c1b0d087c21941568c0adf6214d41d4fb` |
| `maison_market` (`market/`) | Market: fixed price, offers, timed and live auctions | `0x875312d4ccb30c13c86bf457b09655b4462da93a0565eef8f5deba889b7c2a33` |

These are the only official Maison.apt contracts. Each package was published from its own single-use account. Admin of both, and receiver of the Maison fees and royalty share: `0x10d050e05d19968f7eb4d4e99a45167a43300d2db8386f653e3dd18f5f03db0b`. Studio guardian (can only pause): `0x476b66bb17799b2f1c176a835303d3f4f70cb372c3b33edb59590ed70dabee1f`.

The same code was tested on testnet first, at studio `0x08e8627f4558202965dfb4424e095e218d225f2922dac6943fb58a6317f57080` (v6) and market `0xda7622b95e08e08d2c643e44d7be9bd58b56fee4fd469b042e6b19a1955d9532` (v7). Testnet artworks have no value.

### Check the code yourself

The source files in `contract/sources/` and `market/sources/` are byte-for-byte the ones stored on chain (with Windows line endings, kept by `.gitattributes`). With the Aptos CLI:

```
aptos move verify-package --package-dir contract --account 0x6a72bd1d2cdc03757b6fc165483ffe9c1b0d087c21941568c0adf6214d41d4fb --named-addresses maison=0x6a72bd1d2cdc03757b6fc165483ffe9c1b0d087c21941568c0adf6214d41d4fb --url https://api.mainnet.aptoslabs.com
aptos move verify-package --package-dir market --account 0x875312d4ccb30c13c86bf457b09655b4462da93a0565eef8f5deba889b7c2a33 --named-addresses maison=0x6a72bd1d2cdc03757b6fc165483ffe9c1b0d087c21941568c0adf6214d41d4fb,maison_market=0x875312d4ccb30c13c86bf457b09655b4462da93a0565eef8f5deba889b7c2a33 --url https://api.mainnet.aptoslabs.com
```

Both should print `Successfully verified source of package`.

Both packages are published with `upgrade_policy = "immutable"`. Nobody can change their code after publishing, not even us. A new version means a new package at a new address. The five modules described below are the only ones that are ours.

## How it works

### Studio (`contract/sources/studio.move`)

1. **`start_work`.** The user pays the opening fee before Giotto starts painting.
2. **`mint`.** The user pays the closing fee and receives the artwork in their wallet. Two choices are made at mint and are fixed forever:
   - whether the artwork can be edited later;
   - the creator royalty, from 0 to 10%.
3. **The drawing is on-chain.** Each token carries a `Canvas` resource with the compressed drawing (zlib SVG, or compact brush strokes), up to 60,000 bytes. The site signs the SHA3-256 hash of those bytes, so nobody can mint or edit with a different drawing.
4. **`edit`.** Only the current owner can edit, only editable artworks can be edited, and each edit has a fee.
5. **`burn`.** Only the current owner can delete their artwork, and only while they also hold its royalty right, or when the creator share is 0 (`can_burn`). The owner can still send the artwork to an address nobody controls: see [Known limits](#known-limits). The admin cannot burn anyone's artwork. The id of a burned artwork can never be used again.
6. **`refund`.** If a commission fails, the admin can return the opening fee to whoever paid it, from the admin's own account. The contract does not oblige the admin to do it, and the payer cannot claim it alone. The refund is the exact recorded amount, to the exact wallet that paid, and happens once. A refunded commission can never be minted or paid again.
7. **Royalties.**
   - Every artwork carries a single on-chain royalty: **2.5% to Maison plus the creator share (0–10%)**. Every sale in the Maison market pays it into a per-artwork *drawer*. Private transfers pay none, and other marketplaces decide for themselves.
   - The drawer belongs to nobody, and its APT move only to the right holder and to Maison, each for their own share: through `withdraw_royalties` and `withdraw_maison_royalties`, or when the right is sold (`buy_right`). Only APT can be withdrawn: any other asset sent to a drawer stays there forever.
   - The accounting is cumulative: each party can take the total that ever reached the drawer for their share, minus what they already took.
8. **Royalty right.** The creator share belongs to the *right holder*, who at first is the creator.
   - In the contract, the right changes hands only through a fixed-price sale (`list_right` and `buy_right`), priced between 0.1 APT and 10M APT, with a 1% Maison fee. There is no gift function, but the fee can be avoided outside the contract: see [Known limits](#known-limits).
   - `list_right_to` reserves the sale for one buyer (`right_reserved_for`): nobody else can buy it.
   - Before the holder changes, the drawer is settled: the old holder gets everything earned so far, and the new holder gets only future royalties.
9. **`send_to_attic`.** Sends up to 50 objects you own to an address that belongs to nobody. Live artworks of this contract are excluded; use `burn` for those.
10. **Admin powers.** The admin can do the following, and nothing else:
    - refund commissions (point 6);
    - withdraw only the Maison share of a drawer, never the right holder's share;
    - pause and resume `start_work`, `mint` and `edit`. A *guardian* named by the admin can only pause;
    - set the site's signing key;
    - hand over the admin role in two steps (`offer_admin`, then `accept_admin`).

The admin of the market can change the fee for new listings (at most 5%), choose the address that receives it, pause and resume the market, and hand over the role in two steps. A pause stops new listings, auctions and offers, price changes, purchases at a fixed price and accepting an offer. Open auctions go on to the end. The admin cannot touch artworks, bids or offers held by the market.

    Refunds, royalty withdrawals, right sales, burning and the attic can **never** be paused.

### Market (`market/sources/`)

The market trades only Maison.apt artworks: it checks `studio::is_artwork` on every listing.

| Module | What it does | Entry functions |
|---|---|---|
| `house` | Fee, pause, admin, escrow, payment split | `set_fee`, `set_fee_address`, `set_paused`, `offer_admin`, `accept_admin` |
| `exchange` | Fixed price and offers | `list`, `buy`, `set_price`, `cancel`, `make_offer`, `accept_offer`, `cancel_offer` |
| `auction` | Timed auctions (also the engine of live auctions) | `create`, `bid`, `bid_up_to`, `settle`, `cancel` |
| `live` | Live auctions with optional buy-now | `create`, `buy_now` |

- **Every sale pays the token's on-chain royalty first.** Then comes the market fee, currently 1% and capped at 5% by the code. The seller gets the rest. The three parts always add up to the price.
- **Auction timing:**
  - timed auctions last from 1 hour to 30 days;
  - live auctions last from 30 seconds to 24 hours;
  - a late bid extends the auction, by at most 24 hours in total.
- **The minimum raise** of an auction cannot be higher than its starting bid.
- **`bid_up_to`** places a bid with a maximum. On a live auction, a maximum that reaches the buy-now price buys the artwork at that price. If the minimum has moved past your maximum, or the auction ended or closed in the meantime, the transaction does not fail: it records why it missed (`BidMissed`).

The comments in the source are in Italian; names and error codes are in English.

## Run the tests

Install the [Aptos CLI](https://aptos.dev/tools/aptos-cli/), then run from the repository root:

```
aptos move test --package-dir contract
aptos move test --package-dir market
```

Expected result: `contract` 398/398 and `market` 557/557.

The framework dependency is pinned to commit `4f0d278f806da6d7006f98f43a66f774f07e4d37` of `aptos-labs/aptos-framework`.

## Security

**No professional audit has been done.** Instead, these contracts went through repeated internal adversarial reviews, which looked for ways to steal funds, block royalties, abuse admin powers or break auctions.

- Issues that could take a user's funds were fixed before mainnet and became permanent tests. Some confirmed limits were not fixed: they are listed under [Known limits](#known-limits). The tests are in `contract/tests/attack_tests.move`, `contract/tests/audit_tests.move`, `contract/tests/review_v5_tests.move` and `market/tests/audit_tests.move`.
- On 27 December 2026, before opening to the public, we added attacks modelled on real hacks of other contracts and marketplaces, and 200 random sequences checked step by step against an independent model of the balances. They found no way to take a user's funds. The contracts did not change.
- On 30 December 2026 an AI agent reviewed this repository as an outsider. It found no way to steal or lock users' funds. It did find sentences in this README that promised more than the code does, now corrected, and checks that no test covered, now added (`ext_*_tests.move`).
- This is not a substitute for an audit.
- [SECURITY.md](SECURITY.md) covers the website too: what protects it, what was tested and what has not been done.

**Fixed in the version now on mainnet** (tested on testnet as studio v6, market v7): the minimum raise is capped by the starting bid; an owner can no longer burn an artwork whose royalty right belongs to someone else; on live auctions a `bid_up_to` maximum that reaches the buy-now price buys the artwork.

### Known limits

The contracts are immutable, so these stay. None of them lets anyone take funds from a wallet that has not signed. Most are shown by tests in `market/tests/rt_hard_tests.move`.

**Royalty rights**
- **A right can stop earning.** The owner of an artwork cannot burn it while someone else holds its right, but can send it to an address nobody controls, or trade it privately. After that the right may never earn again, even if you have just bought it.
- **A right that looks dead may not be.** With a standard Aptos function, an owner can send an artwork to an unusable address and later take it back.
- **The 1% on right sales can be avoided**, for example by holding the right inside another object that changes hands, or with a low price and a side payment.
- **Right listings do not expire.** If you leave one open, someone can buy the right just before a large sale pays its royalty.
- **The total received by a drawer proves nothing about sales.** Anyone can send APT to it.
- The right of an artwork with a 0% creator share earns nothing.

**Auctions and offers**
- **Your maximum in `bid_up_to` is public** in the transaction. Someone could use it to push you up to that maximum.
- **`bid_up_to` sent twice can raise the price against yourself.** Wait for the first transaction to be confirmed before you send another.
- An auction can be extended by 24 hours in total. At that point the last bid wins.
- An offer is for the artwork only. If the artwork's own address holds other assets, the owner can take them out before accepting.

**Keys and network**
- **The admin is a single key**, for both contracts. Someone who stole it could take future fees and Maison's share of royalties. They could not take users' artworks, bids, offers or the holders' share.
- **The site's signing key is a single key too.** Someone who stole it could authorise mints and use up the id of a paid commission, until the admin replaced the key.
- Aptos can upgrade the framework these contracts run on.

If you find a problem, please open an issue, or write to **info@maisonapt.app** for anything sensitive.
