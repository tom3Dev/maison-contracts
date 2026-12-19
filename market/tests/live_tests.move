// ASTA IN DIRETTA: durata breve, prolungamento contro le puntate all'ultimo secondo,
// "compra subito". Casi normali e tentativi di attacco.
#[test_only]
module maison_market::live_tests {
    use aptos_framework::object;
    use aptos_token_objects::token;
    use maison_market::auction;
    use maison_market::fixtures::{start, start_with_fee, sig, fund, bal, at, mint, drawer, foreign_token,
        owner_of};
    use maison_market::house;
    use maison_market::live;

    const ALICE: address = @0xA11CE;      // venditrice
    const BOB: address = @0xB0B;
    const CAROL: address = @0xCA201;
    const FEE: address = @0xFEE;

    // Alice apre un'asta in diretta: riserva 1.000, rilancio 100, inizia subito (1000), dura
    // 60 secondi (fine 1060), prolungamento N = 10 secondi, al più 25 secondi in tutto (fine
    // massima 1085), compra subito a 50.000. Royalty 5%, commissione 2,5%.
    fun opened(): (object::Object<token::Token>, address) {
        start_with_fee(250);
        fund(BOB, 100000);
        fund(CAROL, 100000);
        let t = mint(b"a", ALICE, 250);
        live::create(&sig(ALICE), t, 1000, 100, 0, 60, 10, 25, 50000, 500);
        (t, auction::last_auction())
    }

    fun end_of(a: address): u64 {
        let (_, _, _, _, _, end, _) = auction::auction_info(a);
        end
    }

    // =====================================================================
    // A. Vita normale
    // =====================================================================

    #[test]
    fun thirty_second_auction() {
        start_with_fee(250);
        fund(BOB, 10000);
        let t = mint(b"a", ALICE, 250);
        live::create(&sig(ALICE), t, 1000, 100, 0, 30, 5, 5, 0, 500);
        let a = auction::last_auction();
        auction::bid(&sig(BOB), a, 10000);
        at(1030);
        auction::settle(a);
        assert!(owner_of(t) == BOB && bal(drawer(b"a")) == 500 && bal(FEE) == 250 && bal(ALICE) == 9250, 0);
    }

    #[test]
    fun created_with_the_given_rules() {
        let (_, a) = opened();
        let (_, seller, reserve, inc, s, e, buy_now) = auction::auction_info(a);
        assert!(seller == ALICE && reserve == 1000 && inc == 100 && s == 1000 && e == 1060 && buy_now == 50000, 0);
        let (ext, max_end) = auction::extension_info(a);
        assert!(ext == 10 && max_end == 1085, 1);
    }

    // =====================================================================
    // B. Prolungamento contro le puntate all'ultimo secondo
    // =====================================================================

    // Fuori dagli ultimi N secondi la fine non si muove.
    #[test]
    fun early_bid_does_not_extend() {
        let (_, a) = opened();
        at(1049);                                   // mancano 11 secondi (> N)
        auction::bid(&sig(BOB), a, 1000);
        assert!(end_of(a) == 1060, 0);
    }

    // Esattamente a N secondi dalla fine: si allunga di N.
    #[test]
    fun bid_at_exactly_n_seconds_extends() {
        let (_, a) = opened();
        at(1050);                                   // mancano 10 secondi (= N)
        auction::bid(&sig(BOB), a, 1000);
        assert!(end_of(a) == 1070, 0);
        let (_, _, end) = auction::last_bid_event();
        assert!(end == 1070, 1);
    }

    // All'ultimo secondo utile: si allunga, e l'altro ha tempo di rispondere.
    #[test]
    fun last_second_bid_extends_and_rival_can_answer() {
        let (t, a) = opened();
        at(1059);
        auction::bid(&sig(BOB), a, 1000);
        assert!(end_of(a) == 1070, 0);
        at(1065);                                   // oltre la fine originale: l'asta è ancora aperta
        auction::bid(&sig(CAROL), a, 2000);
        assert!(end_of(a) == 1080 && bal(BOB) == 100000, 1);
        at(1080);
        auction::settle(a);
        assert!(owner_of(t) == CAROL, 2);
    }

    // I prolungamenti si fermano al tetto: 1060 -> 1070 -> 1080 -> 1085 e poi basta.
    #[test]
    fun extensions_are_capped() {
        let (_, a) = opened();
        at(1059);
        auction::bid(&sig(BOB), a, 1000);
        assert!(end_of(a) == 1070, 0);
        at(1069);
        auction::bid(&sig(CAROL), a, 2000);
        assert!(end_of(a) == 1080, 1);
        at(1079);
        auction::bid(&sig(BOB), a, 3000);
        assert!(end_of(a) == 1085, 2);              // tetto: non 1090
        at(1084);
        auction::bid(&sig(CAROL), a, 4000);
        assert!(end_of(a) == 1085, 3);              // puntata valida, la fine non si muove più
    }

    // Al tetto l'asta finisce di sicuro: nessuna puntata la tiene aperta per sempre.
    #[test]
    #[expected_failure(abort_code = 6, location = maison_market::auction)]
    fun cannot_bid_at_the_cap() {
        let (_, a) = opened();
        at(1059);
        auction::bid(&sig(BOB), a, 1000);
        at(1069);
        auction::bid(&sig(CAROL), a, 2000);
        at(1079);
        auction::bid(&sig(BOB), a, 3000);
        at(1085);
        auction::bid(&sig(CAROL), a, 4000);
    }

    // Dopo un prolungamento non si chiude alla fine originale.
    #[test]
    #[expected_failure(abort_code = 7, location = maison_market::auction)]
    fun cannot_settle_at_original_end_after_extension() {
        let (_, a) = opened();
        at(1059);
        auction::bid(&sig(BOB), a, 1000);
        at(1060);
        auction::settle(a);
    }

    // Senza puntate negli ultimi secondi la fine originale vale: non si punta più.
    #[test]
    #[expected_failure(abort_code = 6, location = maison_market::auction)]
    fun cannot_bid_at_exact_end_without_extension() {
        let (_, a) = opened();
        at(1060);
        auction::bid(&sig(BOB), a, 1000);
    }

    // Una puntata troppo bassa negli ultimi secondi fallisce e NON allunga l'asta.
    #[test]
    #[expected_failure(abort_code = 8, location = maison_market::auction)]
    fun low_bid_cannot_be_used_to_extend() {
        let (_, a) = opened();
        at(1059);
        auction::bid(&sig(BOB), a, 1);
    }

    // =====================================================================
    // C. Regole di creazione
    // =====================================================================

    fun make(duration: u64, extension: u64, max_extra: u64, buy_now: u64) {
        start();
        live::create(&sig(ALICE), mint(b"a", ALICE, 0), 1000, 100, 0, duration, extension, max_extra, buy_now, 500);
    }

    #[test]
    #[expected_failure(abort_code = 1, location = maison_market::live)]
    fun duration_below_thirty_seconds_fails() { make(29, 10, 10, 0) }

    #[test]
    #[expected_failure(abort_code = 1, location = maison_market::live)]
    fun duration_above_one_day_fails() { make(86401, 10, 10, 0) }

    // Limiti del prolungamento: gli stessi dell'asta a tempo (auction::open, errore 14).
    #[test]
    #[expected_failure(abort_code = 14, location = maison_market::auction)]
    fun window_above_one_hour_fails() { make(7200, 3601, 3601, 0) }

    // La finestra non può essere più lunga dell'asta: altrimenti ogni puntata la allungherebbe.
    #[test]
    #[expected_failure(abort_code = 14, location = maison_market::auction)]
    fun window_longer_than_the_auction_fails() { make(60, 61, 61, 0) }

    #[test]
    #[expected_failure(abort_code = 14, location = maison_market::auction)]
    fun max_extra_below_extension_fails() { make(60, 10, 9, 0) }

    #[test]
    #[expected_failure(abort_code = 14, location = maison_market::auction)]
    fun max_extra_above_one_day_fails() { make(60, 10, 86401, 0) }

    #[test]
    #[expected_failure(abort_code = 14, location = maison_market::auction)]
    fun max_extra_without_extension_fails() { make(60, 0, 10, 0) }

    // I bordi permessi: finestra lunga quanto l'asta, un solo secondo, 24 ore in tutto.
    #[test]
    fun widest_and_smallest_allowed_rules() {
        make(60, 60, 86400, 0);
        let (ext, max_end) = auction::extension_info(auction::last_auction());
        assert!(ext == 60 && max_end == 1060 + 86400, 0);
        live::create(&sig(ALICE), mint(b"b", ALICE, 0), 1000, 100, 0, 30, 1, 1, 0, 500);
        live::create(&sig(ALICE), mint(b"c", ALICE, 0), 1000, 100, 0, 86400, 3600, 3600, 0, 500);
    }

    // Diretta senza prolungamento: la fine è fissa.
    #[test]
    fun live_without_extension_has_fixed_end() {
        make(60, 0, 0, 0);
        let a = auction::last_auction();
        fund(BOB, 1000);
        at(1059);
        auction::bid(&sig(BOB), a, 1000);
        assert!(end_of(a) == 1060, 0);
        at(1060);
        auction::settle(a);
    }

    #[test]
    #[expected_failure(abort_code = 3, location = maison_market::live)]
    fun buy_now_not_above_reserve_fails() { make(60, 10, 10, 1000) }

    #[test]
    #[expected_failure(abort_code = 1, location = maison_market::live)]
    fun start_too_far_ahead_fails() {
        start();
        live::create(&sig(ALICE), mint(b"a", ALICE, 0), 1000, 100, 1000 + 7 * 86400 + 1, 60, 10, 10, 0, 500);
    }

    #[test]
    #[expected_failure(abort_code = 1, location = maison_market::auction)]
    fun zero_reserve_fails() {
        start();
        live::create(&sig(ALICE), mint(b"a", ALICE, 0), 0, 100, 0, 60, 10, 10, 0, 500);
    }

    #[test]
    #[expected_failure(abort_code = 6, location = maison_market::house)]
    fun cannot_open_live_auction_on_someone_elses_token() {
        start();
        live::create(&sig(BOB), mint(b"a", ALICE, 0), 1000, 100, 0, 60, 10, 10, 0, 500);
    }

    #[test]
    #[expected_failure(abort_code = 5, location = maison_market::auction)]
    fun scheduled_live_auction_rejects_early_bids() {
        start();
        fund(BOB, 1000);
        live::create(&sig(ALICE), mint(b"a", ALICE, 0), 1000, 100, 5000, 60, 10, 10, 0, 500);
        at(4999);
        auction::bid(&sig(BOB), auction::last_auction(), 1000);
    }

    // =====================================================================
    // D. Compra subito
    // =====================================================================

    #[test]
    fun buy_now_without_bids() {
        let (t, a) = opened();
        live::buy_now(&sig(BOB), a, 50000);
        assert!(owner_of(t) == BOB && bal(BOB) == 50000, 0);
        assert!(bal(drawer(b"a")) == 2500 && bal(FEE) == 1250 && bal(ALICE) == 46250, 1);
        assert!(!auction::is_auction(a) && !object::is_object(a), 2);
    }

    // Con una puntata in corso: chi l'aveva fatta riprende tutto, subito.
    #[test]
    fun buy_now_refunds_the_top_bidder() {
        let (t, a) = opened();
        auction::bid(&sig(BOB), a, 20000);
        live::buy_now(&sig(CAROL), a, 50000);
        assert!(owner_of(t) == CAROL && bal(BOB) == 100000 && bal(CAROL) == 50000 && bal(a) == 0, 0);
        assert!(bal(drawer(b"a")) == 2500 && bal(FEE) == 1250 && bal(ALICE) == 46250, 1);
    }

    // Chi ha la puntata più alta può anche comprare subito: riprende la puntata, paga il prezzo.
    #[test]
    fun top_bidder_can_buy_now() {
        let (t, a) = opened();
        auction::bid(&sig(BOB), a, 20000);
        live::buy_now(&sig(BOB), a, 50000);
        assert!(owner_of(t) == BOB && bal(BOB) == 50000, 0);
    }

    // Le puntate possono superare il "compra subito"; da quel momento non vale più: nessuno
    // compra a meno di quanto un altro ha già offerto.
    // Una puntata che raggiunge il "compra subito" chiude l'asta: non resta niente da comprare.
    #[test]
    #[expected_failure(abort_code = 4, location = maison_market::auction)]
    fun buy_now_is_gone_once_bid_reaches_it() {
        let (_, a) = opened();
        auction::bid(&sig(BOB), a, 50000);
        live::buy_now(&sig(CAROL), a, 50000);
    }

    #[test]
    fun bid_above_buy_now_buys_now_at_that_price() {
        let (t, a) = opened();
        auction::bid(&sig(BOB), a, 60000);
        assert!(owner_of(t) == BOB && !auction::is_auction(a), 0);
    }

    #[test]
    #[expected_failure(abort_code = 12, location = maison_market::auction)]
    fun no_buy_now_if_seller_did_not_set_it() {
        start();
        fund(BOB, 100000);
        live::create(&sig(ALICE), mint(b"a", ALICE, 0), 1000, 100, 0, 60, 10, 10, 0, 500);
        live::buy_now(&sig(BOB), auction::last_auction(), 0);
    }

    // Un'asta a tempo (auction::create) non ha il "compra subito".
    #[test]
    #[expected_failure(abort_code = 12, location = maison_market::auction)]
    fun timed_auction_has_no_buy_now() {
        start();
        fund(BOB, 100000);
        auction::create(&sig(ALICE), mint(b"a", ALICE, 0), 1000, 100, 0, 1000 + 3600, 300, 3600, 500);
        live::buy_now(&sig(BOB), auction::last_auction(), 1000);
    }

    #[test]
    #[expected_failure(abort_code = 13, location = maison_market::auction)]
    fun buy_now_with_wrong_expected_price_fails() {
        let (_, a) = opened();
        live::buy_now(&sig(BOB), a, 49999);
    }

    #[test]
    #[expected_failure(abort_code = 9, location = maison_market::auction)]
    fun seller_cannot_buy_now_own_auction() {
        let (_, a) = opened();
        fund(ALICE, 100000);
        live::buy_now(&sig(ALICE), a, 50000);
    }

    #[test]
    #[expected_failure(abort_code = 6, location = maison_market::auction)]
    fun cannot_buy_now_at_exact_end() {
        let (_, a) = opened();
        at(1060);
        live::buy_now(&sig(BOB), a, 50000);
    }

    #[test]
    #[expected_failure(abort_code = 5, location = maison_market::auction)]
    fun cannot_buy_now_before_start() {
        start();
        fund(BOB, 100000);
        live::create(&sig(ALICE), mint(b"a", ALICE, 0), 1000, 100, 5000, 60, 10, 10, 50000, 500);
        live::buy_now(&sig(BOB), auction::last_auction(), 50000);
    }

    #[test]
    #[expected_failure]    // saldo insufficiente: nulla cambia
    fun cannot_buy_now_without_funds() {
        let (_, a) = opened();
        fund(@0xD0, 49999);
        live::buy_now(&sig(@0xD0), a, 50000);
    }

    // Dopo il "compra subito" l'asta non esiste più: né puntate né chiusura.
    #[test]
    #[expected_failure(abort_code = 4, location = maison_market::auction)]
    fun cannot_settle_after_buy_now() {
        let (_, a) = opened();
        live::buy_now(&sig(BOB), a, 50000);
        at(1060);
        auction::settle(a);
    }

    #[test]
    #[expected_failure(abort_code = 4, location = maison_market::auction)]
    fun cannot_bid_after_buy_now() {
        let (_, a) = opened();
        live::buy_now(&sig(BOB), a, 50000);
        auction::bid(&sig(CAROL), a, 60000);
    }

    #[test]
    #[expected_failure(abort_code = 4, location = maison_market::auction)]
    fun cannot_buy_now_twice() {
        let (_, a) = opened();
        live::buy_now(&sig(BOB), a, 50000);
        live::buy_now(&sig(CAROL), a, 50000);
    }

    // =====================================================================
    // E. Stesse garanzie dell'asta a tempo
    // =====================================================================

    #[test]
    #[expected_failure(abort_code = 11, location = maison_market::auction)]
    fun seller_cannot_cancel_live_auction_with_bids() {
        let (_, a) = opened();
        auction::bid(&sig(BOB), a, 1000);
        auction::cancel(&sig(ALICE), a);
    }

    #[test]
    fun seller_cancels_live_auction_without_bids() {
        let (t, a) = opened();
        auction::cancel(&sig(ALICE), a);
        assert!(owner_of(t) == ALICE, 0);
    }

    #[test]
    #[expected_failure(abort_code = 9, location = maison_market::auction)]
    fun seller_cannot_bid_on_own_live_auction() {
        let (_, a) = opened();
        fund(ALICE, 5000);
        auction::bid(&sig(ALICE), a, 1000);
    }

    #[test]
    #[expected_failure(abort_code = 0x50003, location = aptos_framework::object)]
    fun seller_cannot_pull_token_during_live_auction() {
        let (t, a) = opened();
        auction::bid(&sig(BOB), a, 1000);
        object::transfer(&sig(ALICE), t, ALICE);
    }

    #[test]
    #[expected_failure(abort_code = 4, location = maison_market::auction)]
    fun live_auction_settles_once() {
        let (_, a) = opened();
        auction::bid(&sig(BOB), a, 1000);
        at(1060);
        auction::settle(a);
        auction::settle(a);
    }

    // =====================================================================
    // F. Pausa
    // =====================================================================

    fun pause() { house::set_paused(&sig(@maison_market), true) }

    #[test]
    #[expected_failure(abort_code = 5, location = maison_market::house)]
    fun paused_no_new_live_auction() {
        start();
        pause();
        live::create(&sig(ALICE), mint(b"a", ALICE, 0), 1000, 100, 0, 60, 10, 10, 0, 500);
    }

    // La pausa non ferma le aste gia aperte (correzione M1 dell'audit, 11 dic).
    #[test]
    fun paused_buy_now_still_works() {
        let (t, a) = opened();
        pause();
        live::buy_now(&sig(BOB), a, 50000);
        assert!(owner_of(t) == BOB, 0);
    }

    #[test]
    fun paused_live_bid_still_works() {
        let (t, a) = opened();
        pause();
        auction::bid(&sig(BOB), a, 1000);
        assert!(owner_of(t) == a && auction::is_auction(a), 0);
    }

    // Pausa a metà diretta: l'asta si chiude alla sua fine con la puntata che c'era, e paga.
    #[test]
    fun paused_live_auction_with_bids_still_settles_and_pays() {
        let (t, a) = opened();
        auction::bid(&sig(BOB), a, 10000);
        pause();
        at(1060);
        auction::settle(a);
        assert!(owner_of(t) == BOB && bal(drawer(b"a")) == 500 && bal(FEE) == 250 && bal(ALICE) == 9250, 0);
    }

    // =====================================================================
    // G. Solo opere Maison.apt
    // =====================================================================

    #[test]
    #[expected_failure(abort_code = 8, location = maison_market::house)]
    fun foreign_token_cannot_go_live() {
        start();
        live::create(&sig(ALICE), foreign_token(ALICE), 1000, 100, 0, 60, 10, 10, 0, 500);
    }

}
