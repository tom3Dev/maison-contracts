// PUNTATA SENZA ERRORI DI CORSA (bid_up_to, 17 dic) e registro delle ultime puntate.
// Il caso vero visto in asta: due puntate partono per lo stesso minimo quasi insieme. Con `bid` la
// seconda falliva (E_BID_TOO_LOW, popup del wallet); con bid_up_to entra al minimo nuovo se sta
// sotto il massimo, altrimenti la transazione riesce senza puntare (evento BidMissed).
#[test_only]
module maison_market::bid_up_to_tests {
    use aptos_token_objects::token;
    use aptos_framework::object;
    use maison_market::auction;
    use maison_market::live;
    use maison_market::fixtures::{start_with_fee, sig, fund, bal, at, mint, owner_of};

    const ALICE: address = @0xA11CE;      // venditrice
    const BOB: address = @0xB0B;
    const CAROL: address = @0xCA201;
    const START: u64 = 2000;
    const END: u64 = 2000 + 3600;

    // Riserva 1.000, rilancio 100, da 2000 a 5600, prolungamento 300 s fino a 3600 s.
    fun opened(): (object::Object<token::Token>, address) {
        start_with_fee(250);
        fund(BOB, 100000);
        fund(CAROL, 100000);
        let t = mint(b"a", ALICE, 250);
        auction::create(&sig(ALICE), t, 1000, 100, START, END, 300, 3600, 500);
        (t, auction::last_auction())
    }

    #[test]
    // La corsa vera: Bob e Carol vedono entrambi il minimo 1.100 e puntano. Bob arriva primo;
    // Carol entra lo stesso al minimo nuovo (1.200) perché sta sotto il suo massimo 1.300.
    fun race_same_minimum_second_lands_at_new_minimum() {
        let (_, a) = opened();
        at(START);
        auction::bid_up_to(&sig(BOB), a, 1000, 1000);
        auction::bid_up_to(&sig(BOB), a, 1100, 1100);     // Bob si rialza da solo: vale
        auction::bid_up_to(&sig(CAROL), a, 1100, 1300);   // minimo ora 1.200
        let (who, top) = auction::top_bid(a);
        assert!(who == CAROL && top == 1200, 0);
        assert!(bal(CAROL) == 100000 - 1200 && bal(BOB) == 100000 && bal(a) == 1200, 1);
        let (n, _, _) = auction::missed_events();
        assert!(n == 0, 2);
    }

    #[test]
    // Il minimo è salito oltre il massimo: la transazione RIESCE, niente APT, fine invariata.
    fun above_max_is_a_quiet_miss() {
        let (_, a) = opened();
        at(END - 10);                                     // dentro la finestra di prolungamento
        auction::bid_up_to(&sig(BOB), a, 2000, 2000);
        let end_before = auction_end(a);
        auction::bid_up_to(&sig(CAROL), a, 2000, 2050);   // minimo 2.100 > 2.050
        let (who, top) = auction::top_bid(a);
        assert!(who == BOB && top == 2000 && bal(CAROL) == 100000, 0);
        assert!(auction_end(a) == end_before, 1);         // una puntata mancata non allunga l'asta
        let (n, reason, min_bid) = auction::missed_events();
        assert!(n == 1 && reason == 1 && min_bid == 2100, 2);
    }

    #[test]
    // La cifra voluta vale anche quando è sopra il minimo (un salto voluto non si riduce).
    fun deliberate_jump_is_kept() {
        let (_, a) = opened();
        at(START);
        auction::bid_up_to(&sig(BOB), a, 5000, 5200);
        let (_, top) = auction::top_bid(a);
        assert!(top == 5000, 0);
    }

    #[test]
    // Puntata arrivata dopo la fine, e dopo la chiusura: entrambe senza errore.
    fun after_end_and_after_settle_are_quiet_misses() {
        let (t, a) = opened();
        at(START);
        auction::bid_up_to(&sig(BOB), a, 1000, 1000);
        at(END);
        auction::bid_up_to(&sig(CAROL), a, 1100, 1100);
        let (n, reason, _) = auction::missed_events();
        assert!(n == 1 && reason == 2 && bal(CAROL) == 100000, 0);
        auction::settle(a);
        auction::bid_up_to(&sig(CAROL), a, 1100, 1100);
        let (n2, reason2, min2) = auction::missed_events();
        assert!(n2 == 2 && reason2 == 3 && min2 == 0 && bal(CAROL) == 100000 && owner_of(t) == BOB, 1);
    }

    #[test]
    #[expected_failure(abort_code = 9, location = maison_market::auction)]
    // Non è una corsa: la venditrice non può puntare la propria asta.
    fun seller_still_cannot_bid() {
        let (_, a) = opened();
        at(START);
        auction::bid_up_to(&sig(ALICE), a, 1000, 1000);
    }

    #[test]
    #[expected_failure(abort_code = 5, location = maison_market::auction)]
    fun before_start_still_fails() {
        let (_, a) = opened();
        auction::bid_up_to(&sig(BOB), a, 1000, 1000);
    }

    #[test]
    #[expected_failure(abort_code = 15, location = maison_market::auction)]
    fun max_below_amount_fails() {
        let (_, a) = opened();
        at(START);
        auction::bid_up_to(&sig(BOB), a, 1000, 999);
    }

    #[test]
    // Il registro tiene le ultime 30 puntate, dalla più vecchia, anche quelle fatte con `bid`.
    fun recent_bids_keep_the_last_thirty() {
        let (_, a) = opened();
        at(START);
        let i = 0;
        while (i < 35) {
            let who = if (i % 2 == 0) BOB else CAROL;
            auction::bid(&sig(who), a, 1000 + 100 * i);
            i = i + 1;
        };
        let (who, amount, time) = auction::recent_bids(a);
        assert!(who.length() == 30 && amount.length() == 30 && time.length() == 30, 0);
        assert!(amount[0] == 1000 + 100 * 5 && amount[29] == 1000 + 100 * 34, 1);
        assert!(who[29] == BOB && time[29] == START, 2);
    }

    #[test]
    // Asta in diretta col "compra subito" 50.000: la cifra che lo raggiunge compra al suo prezzo.
    fun amount_reaching_buy_now_buys_at_that_price() {
        start_with_fee(250);
        fund(BOB, 100000);
        let t = mint(b"a", ALICE, 250);
        live::create(&sig(ALICE), t, 1000, 100, 0, 60, 10, 25, 50000, 500);
        let a = auction::last_auction();
        auction::bid_up_to(&sig(BOB), a, 50000, 60000);
        assert!(owner_of(t) == BOB && bal(BOB) == 50000 && !auction::is_auction(a), 0);
    }

    #[test]
    // Il minimo stesso ha raggiunto il "compra subito": si compra a quel prezzo, mai di più,
    // e mai una puntata in testa sopra il "compra subito".
    fun minimum_reaching_buy_now_buys_at_that_price() {
        start_with_fee(250);
        fund(BOB, 100000);
        fund(CAROL, 100000);
        let t = mint(b"a", ALICE, 250);
        live::create(&sig(ALICE), t, 1000, 100, 0, 60, 10, 25, 5000, 500);
        let a = auction::last_auction();
        auction::bid(&sig(BOB), a, 4950);                 // minimo ora 5.050 >= 5.000
        auction::bid_up_to(&sig(CAROL), a, 4000, 5100);
        assert!(owner_of(t) == CAROL && bal(CAROL) == 95000 && bal(BOB) == 100000, 0);
    }

    fun auction_end(a: address): u64 {
        let (_, _, _, _, _, end, _) = auction::auction_info(a);
        end
    }

    // ===== Studio v6 / mercato v7 (19 dic, red team) =====

    #[test]
    #[expected_failure(abort_code = 16, location = maison_market::auction)]
    // Trappola del rilancio: rilancio minimo più alto della riserva -> l'asta non si crea.
    fun increment_above_reserve_is_refused() {
        start_with_fee(250);
        let t = mint(b"a", ALICE, 250);
        auction::create(&sig(ALICE), t, 10, 50000, START, END, 300, 3600, 500);
    }

    #[test]
    #[expected_failure(abort_code = 16, location = maison_market::auction)]
    // Lo stesso tetto vale per l'asta in diretta.
    fun live_increment_above_reserve_is_refused() {
        start_with_fee(250);
        let t = mint(b"a", ALICE, 250);
        live::create(&sig(ALICE), t, 1000, 1001, 0, 600, 0, 0, 5000, 500);
    }

    #[test]
    // Rilancio uguale alla riserva: ammesso (il limite è "al più la riserva").
    fun increment_equal_to_reserve_is_allowed() {
        start_with_fee(250);
        let t = mint(b"a", ALICE, 250);
        auction::create(&sig(ALICE), t, 1000, 1000, START, END, 300, 3600, 500);
        assert!(auction::is_auction(auction::last_auction()), 0);
    }

    #[test]
    // Il caso del red team: col rilancio la trappola non rende più. Riserva 10: chi punta 10 col massimo
    // predefinito (cifra + 2 rilanci) paga al più 30, non 100.010.
    fun increment_trap_is_bounded() {
        start_with_fee(250);
        fund(BOB, 100000);
        fund(CAROL, 100000);
        let t = mint(b"a", ALICE, 250);
        auction::create(&sig(ALICE), t, 10, 10, START, END, 300, 3600, 500);
        let a = auction::last_auction();
        at(START);
        auction::bid_up_to(&sig(CAROL), a, 10, 10);          // il complice arriva un attimo prima
        auction::bid_up_to(&sig(BOB), a, 10, 10 + 2 * 10);  // la vittima entra al minimo nuovo
        let (who, top) = auction::top_bid(a);
        assert!(who == BOB && top == 20 && bal(BOB) == 100000 - 20, 0);
    }

    #[test]
    // Asta in diretta: compra subito 1.500, rilancio 1.000. Dopo la prima puntata il minimo è 2.000, sopra il
    // compra subito. Chi firma un massimo di 1.600 (copre il compra subito) COMPRA a 1.500, mai di più.
    fun bid_up_to_buys_now_when_minimum_passed_buy_now() {
        start_with_fee(250);
        fund(BOB, 100000);
        fund(CAROL, 100000);
        let t = mint(b"a", ALICE, 250);
        live::create(&sig(ALICE), t, 1000, 1000, 0, 600, 0, 0, 1500, 500);
        let a = auction::last_auction();
        auction::bid_up_to(&sig(BOB), a, 1000, 1000);
        auction::bid_up_to(&sig(CAROL), a, 1100, 1600);
        assert!(owner_of(t) == CAROL && bal(CAROL) == 100000 - 1500 && bal(BOB) == 100000, 0);
        let (n, _, _) = auction::missed_events();
        assert!(n == 0, 1);
    }

    #[test]
    // Massimo sotto il compra subito e sotto il minimo: resta una puntata mancata, niente APT.
    fun bid_up_to_below_buy_now_and_minimum_misses() {
        start_with_fee(250);
        fund(BOB, 100000);
        fund(CAROL, 100000);
        let t = mint(b"a", ALICE, 250);
        live::create(&sig(ALICE), t, 1000, 1000, 0, 600, 0, 0, 1500, 500);
        let a = auction::last_auction();
        auction::bid_up_to(&sig(BOB), a, 1000, 1000);
        auction::bid_up_to(&sig(CAROL), a, 1100, 1400);
        let (n, reason, _) = auction::missed_events();
        assert!(n == 1 && reason == 1 && bal(CAROL) == 100000 && owner_of(t) != CAROL, 0);
    }
}
