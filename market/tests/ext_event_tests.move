// Outside review, 30 December 2026. The market's events are what indexers, the site and other agents read,
// and no test checked them. Event fields are private and the source must stay byte-equal to the chain (no new
// #[test_only] helpers there), so each payload is compared through its BCS bytes, field by field, in order.
#[test_only]
module maison_market::ext_event_tests {
    use std::bcs;
    use aptos_framework::event;
    use aptos_framework::object;
    use maison_market::auction;
    use maison_market::exchange;
    use maison_market::fixtures::{start_with_fee, sig, fund, at, mint, drawer};
    use maison_market::house;
    use maison_market::live;

    const ALICE: address = @0xA11CE;
    const BOB: address = @0xB0B;
    const CAROL: address = @0xCA201;
    const MARKET: address = @0xBEEF;

    fun a(b: &mut vector<u8>, x: address) { b.append(bcs::to_bytes(&x)) }
    fun n(b: &mut vector<u8>, x: u64) { b.append(bcs::to_bytes(&x)) }
    fun last<T: drop + store>(count: u64): vector<u8> {
        let v = event::emitted_events<T>();
        assert!(v.length() == count, 900);
        bcs::to_bytes(&v[count - 1])
    }

    #[test]
    fun ext_events_of_a_listing_and_a_sale() {
        start_with_fee(100);
        fund(BOB, 100000);
        let t = mint(b"a", ALICE, 750);                   // royalty 10%
        let ta = object::object_address(&t);
        exchange::list(&sig(ALICE), t, 5000, 9000, 100);
        let l = exchange::last_listing();
        let e = vector[]; a(&mut e, l); a(&mut e, ta); a(&mut e, ALICE); n(&mut e, 5000); n(&mut e, 9000); n(&mut e, 100);
        assert!(last<exchange::Listed>(1) == e, 1);
        house::set_fee(&sig(MARKET), 200);
        exchange::set_price(&sig(ALICE), l, 10000, 200);
        let e = vector[]; a(&mut e, l); n(&mut e, 10000); n(&mut e, 200);
        assert!(last<exchange::PriceChanged>(1) == e, 2);
        exchange::buy(&sig(BOB), l, 10000);
        let e = vector[]; a(&mut e, l); a(&mut e, ta); a(&mut e, ALICE); a(&mut e, BOB); n(&mut e, 10000);
        a(&mut e, drawer(b"a")); n(&mut e, 1000); n(&mut e, 200);
        assert!(last<exchange::Sold>(1) == e, 3);
        exchange::list(&sig(BOB), t, 1, 0, 200);
        let l2 = exchange::last_listing();
        exchange::cancel(&sig(BOB), l2);
        let e = vector[]; a(&mut e, l2); a(&mut e, ta); a(&mut e, BOB);
        assert!(last<exchange::Unlisted>(1) == e, 4);
    }

    #[test]
    fun ext_events_of_offers() {
        start_with_fee(100);
        fund(BOB, 100000);
        let t = mint(b"a", ALICE, 750);
        let ta = object::object_address(&t);
        exchange::make_offer(&sig(BOB), t, 400, 9000);
        let o = exchange::last_offer();
        let e = vector[]; a(&mut e, o); a(&mut e, ta); a(&mut e, BOB); n(&mut e, 400); n(&mut e, 9000); n(&mut e, 0);
        assert!(last<exchange::OfferMade>(1) == e, 1);
        exchange::cancel_offer(&sig(BOB), o);
        let e = vector[]; a(&mut e, o); a(&mut e, ta); a(&mut e, BOB); n(&mut e, 400);
        assert!(last<exchange::OfferCanceled>(1) == e, 2);
        exchange::make_offer(&sig(BOB), t, 10000, 9000);
        let o = exchange::last_offer();
        exchange::accept_offer(&sig(ALICE), o, 8900);
        let e = vector[]; a(&mut e, o); a(&mut e, ta); a(&mut e, ALICE); a(&mut e, BOB); n(&mut e, 10000);
        a(&mut e, drawer(b"a")); n(&mut e, 1000); n(&mut e, 100);
        assert!(last<exchange::OfferAccepted>(1) == e, 3);
    }

    #[test]
    fun ext_events_of_an_auction() {
        start_with_fee(100);
        fund(BOB, 100000); fund(CAROL, 100000);
        let t = mint(b"a", ALICE, 750);
        let ta = object::object_address(&t);
        auction::create(&sig(ALICE), t, 1000, 100, 0, 4600, 60, 120, 100);
        let x = auction::last_auction();
        let e = vector[]; a(&mut e, x); a(&mut e, ta); a(&mut e, ALICE); n(&mut e, 1000); n(&mut e, 100); n(&mut e, 1000);
        n(&mut e, 4600); n(&mut e, 60); n(&mut e, 120); n(&mut e, 4720); n(&mut e, 0); n(&mut e, 100);
        assert!(last<auction::AuctionCreated>(1) == e, 1);
        auction::bid(&sig(BOB), x, 1000);
        at(4599);
        auction::bid(&sig(CAROL), x, 10000);
        let e = vector[]; a(&mut e, x); a(&mut e, CAROL); n(&mut e, 10000); n(&mut e, 4660); a(&mut e, BOB); n(&mut e, 1000);
        assert!(last<auction::BidPlaced>(2) == e, 2);
        at(4660);
        auction::settle(x);
        let e = vector[]; a(&mut e, x); a(&mut e, ta); a(&mut e, ALICE); a(&mut e, CAROL); n(&mut e, 10000);
        a(&mut e, drawer(b"a")); n(&mut e, 1000); n(&mut e, 100); e.push_back(0);
        assert!(last<auction::AuctionSettled>(1) == e, 3);
    }

    #[test]
    fun ext_events_of_buy_now_and_of_unsold_auctions() {
        start_with_fee(100);
        fund(BOB, 100000);
        let t = mint(b"a", ALICE, 750);
        let ta = object::object_address(&t);
        live::create(&sig(ALICE), t, 1000, 100, 0, 60, 0, 0, 0, 100);
        let x = auction::last_auction();
        auction::cancel(&sig(ALICE), x);
        let e = vector[]; a(&mut e, x); a(&mut e, ta); a(&mut e, ALICE); a(&mut e, @0x0); n(&mut e, 0);
        assert!(last<auction::AuctionClosed>(1) == e, 1);
        live::create(&sig(ALICE), t, 1000, 100, 0, 60, 0, 0, 0, 100);
        let x = auction::last_auction();
        at(1060);
        auction::settle(x);
        let e = vector[]; a(&mut e, x); a(&mut e, ta); a(&mut e, ALICE); a(&mut e, @0x0); n(&mut e, 0);
        assert!(last<auction::AuctionClosed>(2) == e, 2);
        live::create(&sig(ALICE), t, 1000, 100, 0, 60, 0, 0, 10000, 100);
        let x = auction::last_auction();
        live::buy_now(&sig(BOB), x, 10000);
        let e = vector[]; a(&mut e, x); a(&mut e, ta); a(&mut e, ALICE); a(&mut e, BOB); n(&mut e, 10000);
        a(&mut e, drawer(b"a")); n(&mut e, 1000); n(&mut e, 100); e.push_back(1);
        assert!(last<auction::AuctionSettled>(1) == e, 3);
    }
}
