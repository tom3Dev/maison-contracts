# Security of Maison.apt

This page says what protects your artworks and your money, what has been tested, and what has **not** been done. The contracts are in this repository. The code of the website is private, so what we say about it here is a description you cannot check line by line.

## Report a problem

Write to **info@maisonapt.app** (also in [security.txt](https://maisonapt.app/.well-known/security.txt)), or open an issue if it is not sensitive. Please do not test with other people's artworks or funds. There is no paid bug bounty.

## What protects your funds

- **Your wallet signs everything.** Maison.apt never holds your keys and cannot sign for you. Signing in is a free message, not a transaction.
- **The contracts decide, not the website.** Ownership, sales, offers, auctions and royalties are enforced on Aptos. If the website were offline, buying, selling, withdrawing, giving and burning would still work directly on Aptos. New commissions, mints and edits would not: they need the site's signature.
- **The code is immutable.** Nobody can change the published contracts, including us. The other side of this is that a flaw could not be patched in place: it would need new contracts at new addresses. What we know the contracts do not prevent is listed under "Known limits" in the [README](README.md#known-limits).
- **Admin powers are listed and limited.** See "Admin powers" in the [README](README.md).

## What protects the website

- Sign-in needs a signature from the wallet, made for our site, for one use and for a short time. Signing out ends the session on every browser.
- Every action checks on the server that the artwork, conversation or offer belongs to the wallet that asks.
- Limits per network and per wallet stop floods, and daily budgets cap what abuse can cost.
- **Since 30 December 2026, slow attempts are noticed too.** Someone who tries the locks patiently, or behaves like a normal user while looking for flaws, leaves marks that add up over days. The owner is alerted, and a wallet that insists on different days is paused for 24 hours. A paused wallet can still finish, paint and mint what it paid for. Networks are never paused, because many people can share one. We do not publish the exact thresholds.
- A separate program checks the live site, its files, its domain and the contracts, and alerts the owner if something changes.

## What has been tested

| When | What |
|---|---|
| 9–19 December 2026 | Adversarial reviews of the contracts. Issues that could take a user's funds were fixed before mainnet and became permanent tests. Some limits remain, listed in the README |
| 27 December 2026 | Attacks modelled on real hacks of other projects, and 200 random market sequences checked against an independent model of the balances. No way found to take a user's funds |
| 13–28 December 2026 | Several reviews of the website: sign-in, sessions, payments, outages, floods, the AI painter, the Discord bot |
| 30 December 2026 | Review of the new protection against slow attempts. The reviewer found that it could be misused to lock out innocent people. This was fixed before it went online |
| 30 December 2026 | Review of this repository by an agent acting as an outsider. It put 214 deliberate errors into the contracts, one at a time: the tests caught 187. Of the other 27, 5 change nothing that matters; new tests now catch the other 22. It also corrected claims in these pages that went too far |

These reviews were made by AI agents working separately from the author of the code, who is also helped by AI: they may share its blind spots. They tried real attacks and did not only read the code. The contract tests are in this repository and you can run them. The website tests are private.

## What has not been done

- **No professional audit by a human security firm.**
- No public bug bounty.
- Tests cannot prove that there are no flaws. Use amounts you are comfortable with.
