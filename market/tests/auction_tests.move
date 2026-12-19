// ASTA a tempo: casi normali e tentativi di attacco (expected_failure con codice e modulo precisi).
#[test_only]
module maison_market::auction_tests {
    use aptos_framework::aptos_account;
    use aptos_framework::object;
    use aptos_framework::primary_fungible_store;
    use aptos_framework::fungible_asset::Metadata;
    use aptos_token_objects::token;
    use maison_market::auction;
    use maison_market::fixtures::{start, start_with_fee, sig, fund, bal, at, mint, drawer, foreign_token,
        owner_of};
    use maison_market::house;

    const U64_MAX: u64 = 18446744073709551615;
    const ALICE: address = @0xA11CE;      // venditrice
    const BOB: address = @0xB0B;
    const CAROL: address = @0xCA201;
    const DAVE: address = @0xDA7E;        // un passante
    const FEE: address = @0xFEE;

    const START: u64 = 2000;
    const END: u64 = 2000 + 3600;

    // Alice mette all'asta un'opera con royalty 5%: riserva 1.000, rilancio minimo 100,
    // da 2000 a 5600, prolungamento di 5 minuti (300 s) per al più 1 ora (3600 s). Commissione della Casa 2,5%. Bob e Carol hanno 100.000 a testa.
    fun opened(): (object::Object<token::Token>, address) {
        start_with_fee(250);
        fund(BOB, 100000);
        fund(CAROL, 100000);
        let t = mint(b"a", ALICE, 250);
        auction::create(&sig(ALICE), t, 1000, 100, START, END, 300, 3600, 500);
        (t, auction::last_auction())
    }

    // =====================================================================
    // A. Vita normale
    // =====================================================================

    #[test]
    fun bids_refund_and_settlement() {
        let (t, a) = opened();
        assert!(owner_of(t) == a, 0);
        at(START);
        auction::bid(&sig(BOB), a, 1000);
        assert!(bal(BOB) == 99000 && bal(a) == 1000, 1);
        // Carol supera Bob: Bob riprende i suoi APT nella stessa transazione.
        auction::bid(&sig(CAROL), a, 10000);
        assert!(bal(BOB) == 100000 && bal(CAROL) == 90000 && bal(a) == 10000, 2);
        let (refunded, refund, end) = auction::last_bid_event();
        assert!(refunded == BOB && refund == 1000 && end == END, 3);
        let (who, top) = auction::top_bid(a);
        assert!(who == CAROL && top == 10000 && auction::min_bid(a) == 10100, 4);
        // Finita l'asta la chiude un passante: token a Carol, APT divisi.
        at(END);
        auction::settle(a);
        assert!(owner_of(t) == CAROL, 5);
        assert!(bal(drawer(b"a")) == 500 && bal(FEE) == 250 && bal(ALICE) == 9250 && bal(a) == 0, 6);
        assert!(!auction::is_auction(a) && !object::is_object(a), 7);
        assert!(bal(DAVE) == 0, 8);
    }

    #[test]
    fun start_zero_means_now() {
        start();
        fund(BOB, 1000);
        let t = mint(b"a", ALICE, 0);
        auction::create(&sig(ALICE), t, 1000, 100, 0, 1000 + 3600, 300, 3600, 500);
        let a = auction::last_auction();
        let (_, _, _, _, s, e, buy_now) = auction::auction_info(a);
        assert!(s == 1000 && e == 4600 && buy_now == 0, 0);
        auction::bid(&sig(BOB), a, 1000);
    }

    #[test]
    fun same_bidder_raises_own_bid() {
        let (_, a) = opened();
        at(START);
        auction::bid(&sig(BOB), a, 1000);
        auction::bid(&sig(BOB), a, 5000);
        assert!(bal(BOB) == 95000 && bal(a) == 5000, 0);
    }

    #[test]
    fun exact_minimum_increment_is_enough() {
        let (_, a) = opened();
        at(START);
        auction::bid(&sig(BOB), a, 1000);
        auction::bid(&sig(CAROL), a, 1100);
        assert!(bal(BOB) == 100000 && bal(a) == 1100, 0);
    }

    #[test]
    fun no_bids_token_returns_to_seller() {
        let (t, a) = opened();
        at(END);
        auction::settle(a);
        assert!(owner_of(t) == ALICE && !object::is_object(a), 0);
    }

    #[test]
    fun seller_cancels_before_any_bid() {
        let (t, a) = opened();
        auction::cancel(&sig(ALICE), a);
        assert!(owner_of(t) == ALICE && !auction::is_auction(a), 0);
    }

    // =====================================================================
    // B. Tempi
    // =====================================================================

    #[test]
    #[expected_failure(abort_code = 5, location = maison_market::auction)]
    fun cannot_bid_before_start() {
        let (_, a) = opened();
        at(START - 1);
        auction::bid(&sig(BOB), a, 1000);
    }

    #[test]
    #[expected_failure(abort_code = 6, location = maison_market::auction)]
    fun cannot_bid_at_exact_end() {
        let (_, a) = opened();
        at(END);
        auction::bid(&sig(BOB), a, 1000);
    }

    #[test]
    #[expected_failure(abort_code = 6, location = maison_market::auction)]
    fun cannot_bid_after_end() {
        let (_, a) = opened();
        at(END + 500);
        auction::bid(&sig(BOB), a, 1000);
    }

    #[test]
    #[expected_failure(abort_code = 7, location = maison_market::auction)]
    fun cannot_settle_one_second_before_end() {
        let (_, a) = opened();
        at(START);
        auction::bid(&sig(BOB), a, 1000);
        at(END - 1);
        auction::settle(a);
    }

    // Chi ha la puntata più alta non può chiudere in anticipo per fermare i rilanci.
    #[test]
    #[expected_failure(abort_code = 7, location = maison_market::auction)]
    fun cannot_settle_before_start() {
        let (_, a) = opened();
        auction::settle(a);
    }

    #[test]
    #[expected_failure(abort_code = 3, location = maison_market::auction)]
    fun cannot_create_shorter_than_one_hour() {
        start();
        auction::create(&sig(ALICE), mint(b"a", ALICE, 0), 1000, 100, 2000, 2000 + 3599, 300, 3600, 500);
    }

    #[test]
    #[expected_failure(abort_code = 3, location = maison_market::auction)]
    fun cannot_create_longer_than_thirty_days() {
        start();
        auction::create(&sig(ALICE), mint(b"a", ALICE, 0), 1000, 100, 2000, 2000 + 30 * 86400 + 1, 300, 3600, 500);
    }

    #[test]
    #[expected_failure(abort_code = 3, location = maison_market::auction)]
    fun cannot_create_with_end_before_start() {
        start();
        auction::create(&sig(ALICE), mint(b"a", ALICE, 0), 1000, 100, 5000, 4000, 300, 3600, 500);
    }

    #[test]
    #[expected_failure(abort_code = 3, location = maison_market::auction)]
    fun cannot_create_with_end_in_the_past() {
        start();
        auction::create(&sig(ALICE), mint(b"a", ALICE, 0), 1000, 100, 0, 999, 300, 3600, 500);
    }

    #[test]
    #[expected_failure(abort_code = 3, location = maison_market::auction)]
    fun cannot_create_starting_too_far_ahead() {
        start();
        let s = 1000 + 30 * 86400 + 1;
        auction::create(&sig(ALICE), mint(b"a", ALICE, 0), 1000, 100, s, s + 3600, 300, 3600, 500);
    }

    // Fine al massimo di u64: i conti sui tempi non traboccano, la durata è solo troppo lunga.
    #[test]
    #[expected_failure(abort_code = 3, location = maison_market::auction)]
    fun end_at_u64_max_is_just_too_long() {
        start();
        auction::create(&sig(ALICE), mint(b"a", ALICE, 0), 1000, 100, 0, U64_MAX, 300, 3600, 500);
    }

    // =====================================================================
    // C. Puntate non valide
    // =====================================================================

    #[test]
    #[expected_failure(abort_code = 8, location = maison_market::auction)]
    fun first_bid_below_reserve_fails() {
        let (_, a) = opened();
        at(START);
        auction::bid(&sig(BOB), a, 999);
    }

    #[test]
    #[expected_failure(abort_code = 8, location = maison_market::auction)]
    fun bid_below_increment_fails() {
        let (_, a) = opened();
        at(START);
        auction::bid(&sig(BOB), a, 1000);
        auction::bid(&sig(CAROL), a, 1099);
    }

    #[test]
    #[expected_failure(abort_code = 8, location = maison_market::auction)]
    fun equal_bid_fails() {
        let (_, a) = opened();
        at(START);
        auction::bid(&sig(BOB), a, 1000);
        auction::bid(&sig(CAROL), a, 1000);
    }

    #[test]
    #[expected_failure(abort_code = 9, location = maison_market::auction)]
    fun seller_cannot_bid_on_own_auction() {
        let (_, a) = opened();
        fund(ALICE, 5000);
        at(START);
        auction::bid(&sig(ALICE), a, 1000);
    }

    #[test]
    #[expected_failure]    // saldo insufficiente: la puntata non entra e nulla cambia
    fun cannot_bid_more_than_balance() {
        let (_, a) = opened();
        at(START);
        auction::bid(&sig(BOB), a, 100001);
    }

    #[test]
    #[expected_failure(abort_code = 4, location = maison_market::auction)]
    fun cannot_bid_on_nothing() {
        start();
        fund(BOB, 1000);
        auction::bid(&sig(BOB), @0x1234, 1000);
    }

    #[test]
    #[expected_failure(abort_code = 1, location = maison_market::auction)]
    fun cannot_create_with_zero_reserve() {
        start();
        auction::create(&sig(ALICE), mint(b"a", ALICE, 0), 0, 100, START, END, 300, 3600, 500);
    }

    #[test]
    #[expected_failure(abort_code = 2, location = maison_market::auction)]
    fun cannot_create_with_zero_increment() {
        start();
        auction::create(&sig(ALICE), mint(b"a", ALICE, 0), 1000, 0, START, END, 300, 3600, 500);
    }

    #[test]
    #[expected_failure(abort_code = 6, location = maison_market::house)]
    fun cannot_auction_someone_elses_token() {
        start();
        auction::create(&sig(BOB), mint(b"a", ALICE, 0), 1000, 100, START, END, 300, 3600, 500);
    }

    // Puntata vicina al massimo di u64 + rilancio: il minimo successivo supera u64. Nessun
    // overflow: semplicemente nessuna puntata può più superarla.
    #[test]
    #[expected_failure(abort_code = 8, location = maison_market::auction)]
    fun huge_bid_plus_increment_does_not_overflow() {
        let (_, a) = opened();
        fund(BOB, U64_MAX - 100000 - 50);
        fund(CAROL, U64_MAX - 100000);
        at(START);
        auction::bid(&sig(BOB), a, U64_MAX - 50);
        assert!(auction::min_bid(a) == (U64_MAX as u128) + 50, 0);
        auction::bid(&sig(CAROL), a, U64_MAX);
    }

    // Una vendita al massimo di u64 si chiude e i conti tornano all'octa.
    #[test]
    fun huge_sale_settles_without_overflow() {
        start_with_fee(500);
        let t = mint(b"a", ALICE, 750);
        auction::create(&sig(ALICE), t, 1000, 100, START, END, 300, 3600, 500);
        let a = auction::last_auction();
        fund(BOB, U64_MAX);
        at(START);
        auction::bid(&sig(BOB), a, U64_MAX);
        at(END);
        auction::settle(a);
        let (r, f, s) = house::split(U64_MAX, 1000, 10000, 500);
        assert!(bal(drawer(b"a")) == r && bal(FEE) == f && bal(ALICE) == s && bal(BOB) == 0, 0);
        assert!((r as u128) + (f as u128) + (s as u128) == (U64_MAX as u128), 1);
    }

    // =====================================================================
    // D. Chiusura e annullamento
    // =====================================================================

    #[test]
    #[expected_failure(abort_code = 4, location = maison_market::auction)]
    fun cannot_settle_twice() {
        let (_, a) = opened();
        at(START);
        auction::bid(&sig(BOB), a, 1000);
        at(END);
        auction::settle(a);
        auction::settle(a);
    }

    #[test]
    #[expected_failure(abort_code = 11, location = maison_market::auction)]
    fun seller_cannot_cancel_with_bids() {
        let (_, a) = opened();
        at(START);
        auction::bid(&sig(BOB), a, 1000);
        auction::cancel(&sig(ALICE), a);
    }

    // Nemmeno ad asta finita: con una puntata l'unica uscita è la chiusura, che paga e consegna.
    #[test]
    #[expected_failure(abort_code = 11, location = maison_market::auction)]
    fun seller_cannot_cancel_with_bids_after_end() {
        let (_, a) = opened();
        at(START);
        auction::bid(&sig(BOB), a, 1000);
        at(END + 1);
        auction::cancel(&sig(ALICE), a);
    }

    #[test]
    #[expected_failure(abort_code = 10, location = maison_market::auction)]
    fun stranger_cannot_cancel() {
        let (_, a) = opened();
        auction::cancel(&sig(BOB), a);
    }

    #[test]
    #[expected_failure(abort_code = 10, location = maison_market::auction)]
    fun admin_cannot_cancel() {
        let (_, a) = opened();
        auction::cancel(&sig(@maison_market), a);
    }

    #[test]
    #[expected_failure(abort_code = 4, location = maison_market::auction)]
    fun cannot_bid_after_cancel() {
        let (_, a) = opened();
        auction::cancel(&sig(ALICE), a);
        at(START);
        auction::bid(&sig(BOB), a, 1000);
    }

    #[test]
    #[expected_failure(abort_code = 4, location = maison_market::auction)]
    fun cannot_cancel_after_settle() {
        let (_, a) = opened();
        at(END);
        auction::settle(a);
        auction::cancel(&sig(ALICE), a);
    }

    // =====================================================================
    // E. Nessuno tocca il deposito (token e APT delle puntate)
    // =====================================================================

    #[test]
    #[expected_failure(abort_code = 0x50003, location = aptos_framework::object)]
    fun seller_cannot_pull_token_during_auction() {
        let (t, a) = opened();
        at(START);
        auction::bid(&sig(BOB), a, 1000);
        object::transfer(&sig(ALICE), t, ALICE);
    }

    #[test]
    #[expected_failure(abort_code = 0x50003, location = aptos_framework::object)]
    fun seller_cannot_move_the_auction_object() {
        let (_, a) = opened();
        object::transfer_call(&sig(ALICE), a, ALICE);
    }

    // Gli APT della puntata stanno nel deposito APT dell'oggetto-asta. La venditrice prova a
    // spostare quel deposito: bloccato.
    #[test]
    #[expected_failure(abort_code = 0x50003, location = aptos_framework::object)]
    fun seller_cannot_take_the_bid_store() {
        let (_, a) = opened();
        at(START);
        auction::bid(&sig(BOB), a, 1000);
        let apt = object::address_to_object<Metadata>(@0xa);
        let store = primary_fungible_store::primary_store_address(a, apt);
        object::transfer_call(&sig(ALICE), store, ALICE);
    }

    // Prelevare gli APT delle puntate direttamente dal deposito dell'asta, come se fosse proprio.
    // ATTENZIONE: se l'oggetto-asta fosse di proprietà della venditrice (come nell'esempio di
    // aptos-core) questo prelievo RIUSCIREBBE: il framework accetta chi possiede il deposito
    // anche indirettamente. Per questo il proprietario è "nessuno" (house::nobody).
    fun drain(thief: address, a: address) {
        let apt = object::address_to_object<Metadata>(@0xa);
        let store = primary_fungible_store::primary_store(a, apt);
        aptos_framework::dispatchable_fungible_asset::transfer(
            &sig(thief), store, primary_fungible_store::ensure_primary_store_exists(thief, apt), 1000);
    }

    #[test]
    #[expected_failure(abort_code = 0x50008, location = aptos_framework::fungible_asset)]
    fun seller_cannot_withdraw_from_the_bid_store() {
        let (_, a) = opened();
        at(START);
        auction::bid(&sig(BOB), a, 1000);
        drain(ALICE, a);
    }

    #[test]
    #[expected_failure(abort_code = 0x50008, location = aptos_framework::fungible_asset)]
    fun admin_cannot_withdraw_from_the_bid_store() {
        let (_, a) = opened();
        at(START);
        auction::bid(&sig(BOB), a, 1000);
        drain(@maison_market, a);
    }

    // Nemmeno chi ha puntato può riprendersi la puntata lasciando l'asta "vinta" a vuoto.
    #[test]
    #[expected_failure(abort_code = 0x50008, location = aptos_framework::fungible_asset)]
    fun bidder_cannot_withdraw_own_bid_from_the_store() {
        let (_, a) = opened();
        at(START);
        auction::bid(&sig(BOB), a, 1000);
        drain(BOB, a);
    }

    #[test]
    fun escrow_object_belongs_to_nobody() {
        let (t, a) = opened();
        assert!(object::owner(object::address_to_object<object::ObjectCore>(a)) == house::nobody(), 0);
        assert!(object::root_owner(t) == @0x0, 1);
        assert!(!object::owns(t, ALICE) && !object::owns(t, @maison_market), 2);
    }

    #[test]
    #[expected_failure(abort_code = 0x50003, location = aptos_framework::object)]
    fun admin_cannot_pull_token_during_auction() {
        let (t, _) = opened();
        object::transfer(&sig(@maison_market), t, @maison_market);
    }

    // APT mandati per sbaglio all'asta non cambiano i conti: si paga la puntata registrata.
    #[test]
    fun stray_apt_does_not_change_the_math() {
        let (t, a) = opened();
        fund(DAVE, 5000);
        aptos_account::transfer(&sig(DAVE), a, 5000);
        at(START);
        auction::bid(&sig(BOB), a, 1000);
        auction::bid(&sig(CAROL), a, 10000);
        assert!(bal(BOB) == 100000, 0);
        at(END);
        auction::settle(a);
        assert!(owner_of(t) == CAROL && bal(ALICE) == 9250 && bal(a) == 5000, 1);
    }

    // =====================================================================
    // F. La Casa cambia commissione o indirizzo ad asta aperta
    // =====================================================================

    // La Casa alza la commissione a puntate fatte: vale quella della nascita.
    #[test]
    fun fee_raised_during_auction_does_not_apply() {
        let (_, a) = opened();
        at(START);
        auction::bid(&sig(BOB), a, 10000);
        house::set_fee(&sig(@maison_market), 500);
        at(END);
        auction::settle(a);
        assert!(bal(FEE) == 250 && bal(ALICE) == 9250, 0);
    }

    // L'indirizzo che incassa la commissione è quello al momento della chiusura.
    #[test]
    fun fee_goes_to_current_fee_address() {
        let (_, a) = opened();
        at(START);
        auction::bid(&sig(BOB), a, 10000);
        house::set_fee_address(&sig(@maison_market), DAVE);
        at(END);
        auction::settle(a);
        assert!(bal(DAVE) == 250 && bal(FEE) == 0, 0);
    }

    // =====================================================================
    // G. Pausa: ferma le azioni nuove, mai le uscite
    // =====================================================================

    fun pause() { house::set_paused(&sig(@maison_market), true) }

    #[test]
    #[expected_failure(abort_code = 5, location = maison_market::house)]
    fun paused_no_new_auction() {
        start();
        pause();
        auction::create(&sig(ALICE), mint(b"a", ALICE, 0), 1000, 100, START, END, 300, 3600, 500);
    }

    // La pausa non ferma le aste gia aperte (correzione M1 dell'audit, 11 dic).
    #[test]
    fun paused_bid_still_works() {
        let (t, a) = opened();
        at(START);
        pause();
        auction::bid(&sig(BOB), a, 1000);
        assert!(owner_of(t) == a && auction::is_auction(a), 0);
    }

    // In pausa un'asta con puntate si chiude e paga lo stesso: l'admin non blocca i fondi.
    #[test]
    fun paused_auction_with_bids_still_settles_and_pays() {
        let (t, a) = opened();
        at(START);
        auction::bid(&sig(BOB), a, 1000);
        auction::bid(&sig(CAROL), a, 10000);
        pause();
        at(END);
        auction::settle(a);
        assert!(owner_of(t) == CAROL && bal(BOB) == 100000, 0);
        assert!(bal(drawer(b"a")) == 500 && bal(FEE) == 250 && bal(ALICE) == 9250, 1);
    }

    #[test]
    fun paused_auction_without_bids_can_be_cancelled_or_settled() {
        let (t, a) = opened();
        let t2 = mint(b"b", ALICE, 0);
        auction::create(&sig(ALICE), t2, 1000, 100, START, END, 300, 3600, 500);
        let a2 = auction::last_auction();
        pause();
        auction::cancel(&sig(ALICE), a);
        at(END);
        auction::settle(a2);
        assert!(owner_of(t) == ALICE && owner_of(t2) == ALICE, 0);
    }

    // =====================================================================
    // H. Solo opere Maison.apt
    // =====================================================================

    #[test]
    #[expected_failure(abort_code = 8, location = maison_market::house)]
    fun foreign_token_cannot_be_auctioned() {
        start();
        auction::create(&sig(ALICE), foreign_token(ALICE), 1000, 100, START, END, 300, 3600, 500);
    }

    // =====================================================================
    // I. Prolungamento scelto dal venditore (qui: ultimi 5 minuti -> fine + 5 minuti, al più + 1 ora)
    // =====================================================================

    fun end_of(a: address): u64 {
        let (_, _, _, _, _, end, _) = auction::auction_info(a);
        end
    }

    #[test]
    fun extension_rules_are_the_sellers() {
        let (_, a) = opened();
        let (ext, max_end) = auction::extension_info(a);
        assert!(ext == 300 && max_end == END + 3600, 0);
    }

    #[test]
    fun bid_before_last_five_minutes_does_not_extend() {
        let (_, a) = opened();
        at(END - 301);
        auction::bid(&sig(BOB), a, 1000);
        assert!(end_of(a) == END, 0);
    }

    #[test]
    fun bid_at_exactly_five_minutes_extends() {
        let (_, a) = opened();
        at(END - 300);
        auction::bid(&sig(BOB), a, 1000);
        assert!(end_of(a) == END + 300, 0);
    }

    // All'ultimo secondo: la fine si sposta e l'altro ha il tempo di rispondere.
    #[test]
    fun last_second_bid_extends_and_rival_can_answer() {
        let (t, a) = opened();
        at(END - 1);
        auction::bid(&sig(BOB), a, 1000);
        assert!(end_of(a) == END + 300, 0);
        at(END + 100);                              // oltre la fine originale: ancora aperta
        auction::bid(&sig(CAROL), a, 2000);
        assert!(end_of(a) == END + 600 && bal(BOB) == 100000, 1);
        at(END + 600);
        auction::settle(a);
        assert!(owner_of(t) == CAROL, 2);
    }

    #[test]
    #[expected_failure(abort_code = 7, location = maison_market::auction)]
    fun cannot_settle_at_original_end_after_extension() {
        let (_, a) = opened();
        at(END - 1);
        auction::bid(&sig(BOB), a, 1000);
        at(END);
        auction::settle(a);
    }

    // Dodici prolungamenti da 5 minuti fanno 1 ora: lì la fine si ferma.
    #[test]
    fun extensions_stop_at_one_hour() {
        let (_, a) = opened();
        let i = 0;
        while (i < 12) {
            at(end_of(a) - 1);
            auction::bid(&sig(if (i % 2 == 0) BOB else CAROL), a, 1000 + i * 100);
            i += 1;
        };
        assert!(end_of(a) == END + 3600, 0);
        at(END + 3599);
        auction::bid(&sig(BOB), a, 5000);           // puntata valida, ma la fine non si muove più
        assert!(end_of(a) == END + 3600, 1);
    }

    #[test]
    #[expected_failure(abort_code = 6, location = maison_market::auction)]
    fun cannot_bid_at_the_one_hour_cap() {
        let (_, a) = opened();
        let i = 0;
        while (i < 12) {
            at(end_of(a) - 1);
            auction::bid(&sig(if (i % 2 == 0) BOB else CAROL), a, 1000 + i * 100);
            i += 1;
        };
        at(END + 3600);
        auction::bid(&sig(BOB), a, 5000);
    }

    // Una puntata troppo bassa negli ultimi minuti fallisce e NON allunga l'asta.
    #[test]
    #[expected_failure(abort_code = 8, location = maison_market::auction)]
    fun low_bid_cannot_be_used_to_extend() {
        let (_, a) = opened();
        at(END - 1);
        auction::bid(&sig(BOB), a, 1);
    }

    // =====================================================================
    // J. Un'opera all'asta non si può eliminare: studio::burn chiede il proprietario diretto,
    //    che è il deposito. Né la venditrice né chi sta vincendo possono farla sparire.
    // =====================================================================

    #[test]
    #[expected_failure(abort_code = 9, location = maison::studio)]
    fun seller_cannot_burn_an_auctioned_artwork() {
        let (t, a) = opened();
        at(START);
        auction::bid(&sig(BOB), a, 1000);
        maison::studio::burn(&sig(ALICE), object::object_address(&t));
    }

    #[test]
    #[expected_failure(abort_code = 9, location = maison::studio)]
    fun top_bidder_cannot_burn_an_auctioned_artwork() {
        let (t, a) = opened();
        at(START);
        auction::bid(&sig(BOB), a, 1000);
        maison::studio::burn(&sig(BOB), object::object_address(&t));
    }

    // =====================================================================
    // K. I tempi li decide il venditore; il contratto tiene solo i limiti di sicurezza
    // =====================================================================

    fun make(duration: u64, extension: u64, max_extra: u64): address {
        start();
        fund(BOB, 100000);
        auction::create(&sig(ALICE), mint(b"a", ALICE, 0), 1000, 100, START, START + duration, extension, max_extra, 500);
        auction::last_auction()
    }

    // Nessun prolungamento: la fine è fissa e l'ultimo secondo conta.
    #[test]
    fun no_extension_means_fixed_end() {
        let a = make(3600, 0, 0);
        let (ext, max_end) = auction::extension_info(a);
        assert!(ext == 0 && max_end == END, 0);
        at(END - 1);
        auction::bid(&sig(BOB), a, 1000);
        assert!(end_of(a) == END, 1);
        at(END);
        auction::settle(a);
    }

    // I bordi permessi: finestra di 1 ora su un'asta di 1 ora, prolungamento totale di 24 ore.
    #[test]
    fun widest_allowed_rules() {
        let a = make(3600, 3600, 86400);
        let (ext, max_end) = auction::extension_info(a);
        assert!(ext == 3600 && max_end == END + 86400, 0);
        at(START);                                  // finestra = durata: la prima puntata allunga
        auction::bid(&sig(BOB), a, 1000);
        assert!(end_of(a) == END + 3600, 1);
    }

    #[test]
    fun smallest_extension_is_one_second() {
        let a = make(3600, 1, 1);
        at(END - 1);
        auction::bid(&sig(BOB), a, 1000);
        assert!(end_of(a) == END + 1, 0);
        at(END);
        auction::bid(&sig(BOB), a, 2000);           // ancora aperta per quel secondo in più
        assert!(end_of(a) == END + 1, 1);           // tetto raggiunto
    }

    // Il tetto può non essere un multiplo della finestra: l'ultimo prolungamento è più corto.
    #[test]
    fun cap_not_multiple_of_window() {
        let a = make(3600, 300, 450);
        at(END - 1);
        auction::bid(&sig(BOB), a, 1000);
        assert!(end_of(a) == END + 300, 0);
        at(END + 299);
        auction::bid(&sig(BOB), a, 2000);
        assert!(end_of(a) == END + 450, 1);
    }

    #[test]
    #[expected_failure(abort_code = 14, location = maison_market::auction)]
    fun window_above_one_hour_fails() { make(7200, 3601, 3601); }

    #[test]
    #[expected_failure(abort_code = 14, location = maison_market::auction)]
    fun max_extra_above_one_day_fails() { make(3600, 300, 86401); }

    #[test]
    #[expected_failure(abort_code = 14, location = maison_market::auction)]
    fun max_extra_below_window_fails() { make(3600, 300, 299); }

    #[test]
    #[expected_failure(abort_code = 14, location = maison_market::auction)]
    fun max_extra_without_extension_fails() { make(3600, 0, 600); }

    #[test]
    #[expected_failure(abort_code = 14, location = maison_market::auction)]
    fun extension_without_max_extra_fails() { make(3600, 300, 0); }

    // Tutti i parametri scelti dal venditore si leggono dalle view.
    #[test]
    fun seller_rules_are_readable() {
        start();
        auction::create(&sig(ALICE), mint(b"a", ALICE, 0), 7777, 55, 5000, 5000 + 86400, 120, 900, 500);
        let a = auction::last_auction();
        let (_, seller, reserve, inc, s, e, buy_now) = auction::auction_info(a);
        assert!(seller == ALICE && reserve == 7777 && inc == 55 && s == 5000 && e == 91400 && buy_now == 0, 0);
        let (ext, max_end) = auction::extension_info(a);
        assert!(ext == 120 && max_end == 91400 + 900 && auction::min_bid(a) == 7777, 1);
    }

    // Rilancio minimo di 1 octa: è il minimo assoluto, e basta 1 octa in più per superare.
    #[test]
    fun one_octa_increment_is_allowed() {
        start();
        fund(BOB, 5000);
        fund(CAROL, 5000);
        auction::create(&sig(ALICE), mint(b"a", ALICE, 0), 1000, 1, START, END, 0, 0, 500);
        let a = auction::last_auction();
        at(START);
        auction::bid(&sig(BOB), a, 1000);
        auction::bid(&sig(CAROL), a, 1001);
        assert!(bal(BOB) == 5000, 0);
    }
}
