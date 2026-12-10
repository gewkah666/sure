---
name: mainland-used-prices
description: Look up second-hand asking prices in mainland China for CNY Other Assets and wishlist items, then write them back through Sure MCP with checkable listings. Use when pricing a held item or a wishlist item the user wants observed. Do not use for depreciation, for accounts that are not Other Assets, or for currencies other than CNY.
---

# Mainland China used prices

Price only two kinds of thing, and only in mainland China, in CNY:

- An Other Asset the family already holds.
- A wishlist item they are observing and do not yet own.

Do not price a Depository, Investment, Crypto, Property, Vehicle, Credit Card, Loan, or Other Liability with this skill. Do not pass `samples` to `record_valuation` for those accounts. That call is rejected, and the balance stays as it was.

## Read the item before searching

Call `get_accounts` for a held item. An Other Asset includes an `item` object: `category`, `brand`, `model`, `specs`, `condition`, `serial_number`, `details`, `mainland_china`, and `auto_valuation_enabled`.

Call `get_wishlist_items` for something they might buy. It returns only items whose status is `observing`. Region is mainland China and the currency is CNY. These rows are not accounts.

Stop if `mainland_china` is false, or the account currency is not CNY. This skill does not price other regions or currencies.

A serial number identifies the item. Never put it in a public search, a listing title, or a citation.

## Which listings count

Keep a listing only when all of these are true:

- It is the same model, not a different model, a bundle, an accessory, or a loose category match.
- You can name the platform, the listing title, the price in CNY, the date you observed it (`YYYY-MM-DD`), and an `http` or `https` URL.
- The observation date is today or earlier.
- You did not invent the platform, title, price, date, or URL.

Drop listings from outside mainland China and listings in any currency other than CNY.

One usable listing is enough to suggest a price. If none survive, do not guess. Do not write a price.

## How to cite a usable price

A price taken from listings is an estimate of grade B:

```text
estimated: Xianyu, Seiko SARB033, https://example.com/listing, 2026-12-01 (grade: B)
```

The prefix is exactly `estimated: ` (lowercase, with the space). The grade is exactly ` (grade: B)`. Keep the citation under 500 characters: platform, a short title, the URL, and the date.

## What you must not write

- Do not derive a price by depreciation, age, original retail, or a new-product price.
- Do not write a price when you have no complete listing.
- Do not store a grade C result. Grade C means the listings are not enough to price the item. Say that plainly. It is not a buy recommendation, and it is not a valuation.
- Do not describe any result from this skill as advice to buy now.

## Held items

Use `record_valuation`. Pass `samples` with at least one complete listing, and cite the price as estimated grade B.

```text
record_valuation({
  account_id: "<other-asset-id>",
  date: "2026-12-01",
  amount: 4200,
  source: "estimated: Xianyu, Seiko SARB033, https://example.com/listing, 2026-12-01 (grade: B)",
  samples: [
    {
      platform: "Xianyu",
      title: "Seiko SARB033",
      price: 4200,
      observed_on: "2026-12-01",
      url: "https://example.com/listing"
    }
  ],
  confidence: "medium"
})
```

This updates the current value. It does not change the recorded purchase price.

If `item.auto_valuation_enabled` is true, the scheduled job owns that value. Do not call `record_valuation` unless the user explicitly asked for a one-time correction. When they did, pass `correction: true`. Otherwise leave the balance unchanged.

A document-backed valuation of some other account still uses `record_valuation` without `samples`, and a grade A or C citation, under the wealth-agent citation rules. That path is not this skill.

## Wishlist items

Use `record_wishlist_quote` for an observing item. Use the same listing and citation rules.

The tool decides the guidance conclusion itself, in this order: cooling-off, an existing holding or replacement item, the target price, the recent trend, then suitability. Its response includes `conclusion`. Do not rewrite that conclusion or turn it into a purchase instruction. Put only factual sample details in `sampling_note`; a note that tells the reader to buy is discarded.

A wishlist quote does not call `set_current_balance` and does not create a valuation. It does not change net worth, an account balance, or a purchase price. Do not call `record_valuation` for a wishlist item.

A guest may read the wishlist and may not store a quote.
