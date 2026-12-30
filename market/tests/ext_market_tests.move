// Outside review, 30 December 2026. Properties the existing suite does not assert (each one kills at
// least one surviving mutant or pins a behaviour that users should be told about).
#[test_only]
module maison_market::ext_market_tests {
    use std::option;
    use std::string::utf8;
    use aptos_framework::aptos_account;
    use aptos_framework::fungible_asset;
    use aptos_framework::object::{Self, ObjectCore};
    use aptos_framework::primary_fungible_store;
    use maison::studio;
    use maison_market::auction;
    use maison_market::exchange;
    use maison_market::fixtures::{start_with_fee, sig, fund, bal, at, mint, owner_of, apt};
    use maison_market::house;
    use maison_market::live;

    const ALICE: address = @0xA11CE;
    const BOB: address = @0xB0B;
    const CAROL: address = @0xCA201;
    const MARKET: address = @0xBEEF;

    // ---------- views a front end shows to people ----------

    // The fee views must return the fee written in the listing/auction, not the fee of today.
    #[test]
    fun ext_fee_views_return_the_recorded_fee() {
        start_with_fee(100);
        let t = mint(b"a", ALICE, 0);
        let u = mint(b"b", ALICE, 0);
        exchange::list(&sig(ALICE), t, 1000, 0, 100);
        let l = exchange::last_listing();
        auction::create(&sig(ALICE), u, 1000, 100, 0, 4600, 0, 0, 100);
        let a = auction::last_auction();
        house::set_fee(&sig(MARKET), 500);
        assert!(exchange::listing_fee(l) == 100 && auction::auction_fee(a) == 100, 0);
        exchange::set_price(&sig(ALICE), l, 2000, 500);
        assert!(exchange::listing_fee(l) == 500, 1);
    }

    #[test]
    #[expected_failure(abort_code = 2, location = maison_market::exchange)]
    fun ext_listing_fee_of_nothing_aborts() { start_with_fee(100); exchange::listing_fee(@0x1234); }

    #[test]
    #[expected_failure(abort_code = 4, location = maison_market::auction)]
    fun ext_auction_fee_of_nothing_aborts() { start_with_fee(100); auction::auction_fee(@0x1234); }

    #[test]
    fun ext_market_pending_admin_view() {
        start_with_fee(100);
        assert!(house::pending_admin() == option::none(), 0);
        house::offer_admin(&sig(MARKET), BOB);
        assert!(house::pending_admin() == option::some(BOB), 1);
        house::accept_admin(&sig(BOB));
        assert!(house::pending_admin() == option::none(), 2);
    }

    // An expired listing still answers is_listing = true and shows a price, but nobody can buy it.
    #[test]
    fun ext_expired_listing_still_looks_open() {
        start_with_fee(100);
        let t = mint(b"a", ALICE, 0);
        exchange::list(&sig(ALICE), t, 1000, 2000, 100);
        let l = exchange::last_listing();
        at(5000);
        assert!(exchange::is_listing(l), 0);
        let (_, _, price, expires) = exchange::listing_info(l);
        assert!(price == 1000 && expires == 2000, 1);
        exchange::set_price(&sig(ALICE), l, 1, 100);      // accepted, but it does not reopen the listing
        assert!(exchange::is_listing(l), 2);
    }

    #[test]
    #[expected_failure(abort_code = 5, location = maison_market::exchange)]
    fun ext_new_price_does_not_revive_an_expired_listing() {
        start_with_fee(100);
        fund(BOB, 1000);
        let t = mint(b"a", ALICE, 0);
        exchange::list(&sig(ALICE), t, 1000, 2000, 100);
        let l = exchange::last_listing();
        at(5000);
        exchange::set_price(&sig(ALICE), l, 1, 100);
        exchange::buy(&sig(BOB), l, 1);
    }

    // min_bid() says 1.050 while 1.040 (buy now) is accepted and wins: the view overstates the minimum.
    #[test]
    fun ext_min_bid_view_can_exceed_the_buy_now_price() {
        start_with_fee(100);
        fund(BOB, 10000); fund(CAROL, 10000);
        let t = mint(b"a", ALICE, 0);
        live::create(&sig(ALICE), t, 1000, 50, 0, 60, 0, 0, 1040, 100);
        let a = auction::last_auction();
        auction::bid(&sig(BOB), a, 1000);
        assert!(auction::min_bid(a) == 1050, 0);
        auction::bid(&sig(CAROL), a, 1040);
        assert!(owner_of(t) == CAROL && bal(CAROL) == 10000 - 1040 && bal(BOB) == 10000, 1);
    }

    // ---------- bid_up_to ----------

    // Success of the transaction says nothing: a wrong address also succeeds, with reason 3.
    #[test]
    fun ext_bid_up_to_on_a_random_address_succeeds_silently() {
        start_with_fee(100);
        fund(BOB, 10000);
        auction::bid_up_to(&sig(BOB), @0xDEADBEEF, 1000, 2000);
        let (n, reason, min) = auction::missed_events();
        assert!(n == 1 && reason == 3 && min == 0 && bal(BOB) == 10000, 0);
    }

    // The network stops (or is congested) across the end: no late bid is possible, the last bid wins.
    #[test]
    fun ext_time_jump_over_the_end_gives_it_to_the_last_bid() {
        start_with_fee(100);
        fund(BOB, 10000); fund(CAROL, 10000);
        let t = mint(b"a", ALICE, 0);
        live::create(&sig(ALICE), t, 1000, 100, 0, 30, 30, 86400, 0, 100);
        let a = auction::last_auction();
        auction::bid(&sig(BOB), a, 1000);                 // extends 1030 -> 1060
        at(1061);
        auction::bid_up_to(&sig(CAROL), a, 9000, 9000);   // too late: a quiet miss, reason 2
        let (_, reason, min) = auction::missed_events();
        assert!(reason == 2 && min == 1100 && bal(CAROL) == 10000, 0);
        auction::settle(a);
        assert!(owner_of(t) == BOB, 1);
    }

    // ---------- what an offer does not cover ----------

    // An offer protects the drawing and the texts (edit counter), not what the artwork HOLDS.
    #[test]
    fun ext_owner_can_empty_the_artwork_before_accepting_an_offer() {
        start_with_fee(100);
        fund(BOB, 10000);
        let t = mint(b"a", ALICE, 0);
        let ta = object::object_address(&t);
        fund(ta, 5000);                                   // the artwork itself holds 5.000 octas
        exchange::make_offer(&sig(BOB), t, 6000, 9000);
        fungible_asset::transfer(&sig(ALICE), primary_fungible_store::primary_store(ta, apt()),
            primary_fungible_store::ensure_primary_store_exists(ALICE, apt()), 5000);
        exchange::accept_offer(&sig(ALICE), exchange::last_offer(), 0);
        assert!(owner_of(t) == BOB && bal(ta) == 0, 0);
    }

    // While listed, instead, the seller cannot empty it: escrow freezes the content too.
    #[test]
    #[expected_failure(abort_code = 327688, location = aptos_framework::fungible_asset)]
    fun ext_seller_cannot_empty_a_listed_artwork() {
        start_with_fee(100);
        let t = mint(b"a", ALICE, 0);
        let ta = object::object_address(&t);
        fund(ta, 5000);
        fund(ALICE, 1);
        exchange::list(&sig(ALICE), t, 6000, 0, 100);
        fungible_asset::transfer(&sig(ALICE), primary_fungible_store::primary_store(ta, apt()),
            primary_fungible_store::primary_store(ALICE, apt()), 5000);
    }

    // The royalty right does not travel with the artwork: a buyer of an own-created, 10% artwork cannot burn it.
    #[test]
    #[expected_failure(abort_code = 34, location = maison::studio)]
    fun ext_market_buyer_cannot_burn_what_was_bought() {
        start_with_fee(100);
        fund(BOB, 1000);
        let t = mint(b"a", ALICE, 1000);
        exchange::list(&sig(ALICE), t, 1000, 0, 100);
        exchange::buy(&sig(BOB), exchange::last_listing(), 1000);
        studio::burn(&sig(BOB), object::object_address(&t));
    }

    // ---------- the same "bare" expected_failure tests, with exact codes ----------

    // 0x5'0003 = permission_denied(ENO_UNGATED_TRANSFERS)
    #[test]
    #[expected_failure(abort_code = 327683, location = aptos_framework::object)]
    fun ext_publisher_cannot_transfer_house_exact() {
        start_with_fee(100);
        let h = object::address_to_object<ObjectCore>(object::create_object_address(&@maison, b"maison-house"));
        object::transfer(&sig(@maison), h, BOB);
    }

    // 0x5'0003: the walk up from the token stops at the escrow, whose transfer is switched off
    #[test]
    #[expected_failure(abort_code = 327683, location = aptos_framework::object)]
    fun ext_transfer_call_cannot_take_from_escrow_exact() {
        start_with_fee(100);
        let t = mint(b"a", ALICE, 0);
        exchange::list(&sig(ALICE), t, 1000, 0, 100);
        object::transfer_call(&sig(ALICE), object::object_address(&t), ALICE);
    }

    #[test]
    #[expected_failure(abort_code = 327688, location = aptos_framework::fungible_asset)]
    fun ext_seller_cannot_spend_the_bid_exact() {
        start_with_fee(100);
        fund(ALICE, 1); fund(BOB, 7000);
        let t = mint(b"a", ALICE, 0);
        auction::create(&sig(ALICE), t, 1000, 1, 0, 4600, 0, 0, 100);
        let e = object::owner(t);
        auction::bid(&sig(BOB), e, 7000);
        fungible_asset::transfer(&sig(ALICE), primary_fungible_store::primary_store(e, apt()),
            primary_fungible_store::primary_store(ALICE, apt()), 1);
    }

    #[test]
    #[expected_failure(abort_code = 65540, location = aptos_framework::fungible_asset)]
    fun ext_cannot_bid_more_than_balance_exact() {
        start_with_fee(100);
        fund(BOB, 999);
        let t = mint(b"a", ALICE, 0);
        auction::create(&sig(ALICE), t, 1000, 1, 0, 4600, 0, 0, 100);
        auction::bid(&sig(BOB), auction::last_auction(), 1000);
    }

    // Anyone can overpay a drawer: the right holder can fake "earnings" before selling the right.
    #[test]
    fun ext_drawer_income_can_be_self_made() {
        start_with_fee(100);
        fund(ALICE, 1000000);
        mint(b"a", ALICE, 1000);
        aptos_account::transfer(&sig(ALICE), studio::drawer_of(utf8(b"a")), 1000000);
        studio::withdraw_royalties(&sig(ALICE), utf8(b"a"), apt());
        let (_, to_holders) = studio::royalty_taken(utf8(b"a"));
        assert!(to_holders == 800000 && bal(ALICE) == 800000, 0);   // costs 20%, looks like a history of sales
    }

    // ---------- max_fee_bps: the seller's only protection against a fee raised a moment before ----------

    fun fee_raised_under_the_seller(): object::Object<aptos_token_objects::token::Token> {
        start_with_fee(100);
        let t = mint(b"a", ALICE, 0);
        house::set_fee(&sig(MARKET), 101);
        t
    }

    #[test]
    #[expected_failure(abort_code = 10, location = maison_market::house)]
    fun ext_list_refuses_a_fee_above_the_accepted_one() {
        let t = fee_raised_under_the_seller();
        exchange::list(&sig(ALICE), t, 1000, 0, 100);
    }

    #[test]
    #[expected_failure(abort_code = 10, location = maison_market::house)]
    fun ext_auction_refuses_a_fee_above_the_accepted_one() {
        let t = fee_raised_under_the_seller();
        auction::create(&sig(ALICE), t, 1000, 100, 0, 4600, 0, 0, 100);
    }

    #[test]
    #[expected_failure(abort_code = 10, location = maison_market::house)]
    fun ext_live_refuses_a_fee_above_the_accepted_one() {
        let t = fee_raised_under_the_seller();
        live::create(&sig(ALICE), t, 1000, 100, 0, 60, 0, 0, 0, 100);
    }

    #[test]
    #[expected_failure(abort_code = 10, location = maison_market::house)]
    fun ext_set_price_refuses_a_fee_above_the_accepted_one() {
        start_with_fee(100);
        let t = mint(b"a", ALICE, 0);
        exchange::list(&sig(ALICE), t, 1000, 0, 100);
        house::set_fee(&sig(MARKET), 101);
        exchange::set_price(&sig(ALICE), exchange::last_listing(), 2000, 100);
    }

    #[test]
    #[expected_failure(abort_code = 4, location = maison_market::house)]
    fun ext_fee_address_cannot_be_0x3() {
        start_with_fee(100);
        house::set_fee_address(&sig(MARKET), @0x3);
    }

    #[test]
    fun ext_market_admin_offer_is_visible_in_events() {
        start_with_fee(100);
        house::offer_admin(&sig(MARKET), BOB);
        assert!(aptos_framework::event::emitted_events<house::AdminOffered>().length() == 1, 0);
    }

    // The owner hides the artwork (framework tombstone) after the offer: it cannot be handed over hidden.
    #[test]
    #[expected_failure(abort_code = 9, location = maison_market::house)]
    fun ext_hidden_artwork_cannot_settle_an_offer() {
        start_with_fee(100);
        fund(BOB, 1000);
        let t = mint(b"a", ALICE, 0);
        exchange::make_offer(&sig(BOB), t, 1000, 9000);
        object::burn(&sig(ALICE), t);
        exchange::accept_offer(&sig(ALICE), exchange::last_offer(), 0);
    }

    // The seller is refused by bid_up_to in every state, not turned into a quiet miss.
    #[test]
    #[expected_failure(abort_code = 9, location = maison_market::auction)]
    fun ext_seller_bid_up_to_after_the_end_still_aborts() {
        start_with_fee(100);
        let t = mint(b"a", ALICE, 0);
        live::create(&sig(ALICE), t, 1000, 100, 0, 60, 0, 0, 0, 100);
        at(2000);
        auction::bid_up_to(&sig(ALICE), auction::last_auction(), 1000, 1000);
    }

    // Too early AND too low: "not started" comes first, never a BidMissed "outbid".
    #[test]
    #[expected_failure(abort_code = 5, location = maison_market::auction)]
    fun ext_bid_up_to_too_early_and_too_low_aborts() {
        start_with_fee(100);
        let t = mint(b"a", ALICE, 0);
        live::create(&sig(ALICE), t, 1000, 100, 5000, 60, 0, 0, 0, 100);
        auction::bid_up_to(&sig(BOB), auction::last_auction(), 1, 1);
    }
}
