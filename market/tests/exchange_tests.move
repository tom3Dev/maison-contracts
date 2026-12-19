// SCAMBIO: inserzioni a prezzo fisso e offerte. Casi normali e tentativi di attacco
// (expected_failure con codice e modulo precisi).
#[test_only]
module maison_market::exchange_tests {
    use aptos_framework::aptos_account;
    use aptos_framework::object;
    use aptos_token_objects::token;
    use maison::studio;
    use maison_market::exchange;
    use maison_market::fixtures::{start, start_with_fee, sig, fund, bal, at, mint, drawer, foreign_token,
        apt, owner_of};
    use maison_market::house;

    const ALICE: address = @0xA11CE;      // venditrice
    const BOB: address = @0xB0B;          // compratore
    const CAROL: address = @0xCA201;
    const FEE: address = @0xFEE;

    // Alice mette in vendita a 10.000 un'opera con royalty 5%; commissione della Casa 2,5%.
    fun listed(): (object::Object<token::Token>, address) {
        start_with_fee(250);
        fund(BOB, 100000);
        let t = mint(b"a", ALICE, 250);
        exchange::list(&sig(ALICE), t, 10000, 0, 500);
        (t, exchange::last_listing())
    }

    // =====================================================================
    // A. Inserzioni
    // =====================================================================

    #[test]
    fun list_and_buy() {
        let (t, l) = listed();
        assert!(owner_of(t) == l, 0);                       // il token è nel deposito
        let (tok, seller, price, expires) = exchange::listing_info(l);
        assert!(tok == object::object_address(&t) && seller == ALICE && price == 10000 && expires == 0, 1);
        exchange::buy(&sig(BOB), l, 10000);
        assert!(owner_of(t) == BOB, 2);
        assert!(bal(drawer(b"a")) == 500 && bal(FEE) == 250 && bal(ALICE) == 9250 && bal(BOB) == 90000, 3);
        assert!(!exchange::is_listing(l) && !object::is_object(l), 4);   // deposito cancellato
    }

    #[test]
    fun buyer_can_relist_and_royalty_is_paid_again() {
        let (t, l) = listed();
        exchange::buy(&sig(BOB), l, 10000);
        fund(CAROL, 20000);
        exchange::list(&sig(BOB), t, 20000, 0, 500);
        exchange::buy(&sig(CAROL), exchange::last_listing(), 20000);
        assert!(owner_of(t) == CAROL && bal(drawer(b"a")) == 1500 && bal(FEE) == 750, 0);
    }

    #[test]
    #[expected_failure(abort_code = 2, location = maison_market::exchange)]
    fun cannot_buy_twice() {
        let (_, l) = listed();
        fund(CAROL, 100000);
        exchange::buy(&sig(BOB), l, 10000);
        exchange::buy(&sig(CAROL), l, 10000);
    }

    #[test]
    #[expected_failure(abort_code = 1, location = maison_market::exchange)]
    fun cannot_list_at_zero() {
        start();
        exchange::list(&sig(ALICE), mint(b"a", ALICE, 0), 0, 0, 500);
    }

    #[test]
    #[expected_failure(abort_code = 6, location = maison_market::house)]
    fun cannot_list_someone_elses_token() {
        start();
        exchange::list(&sig(BOB), mint(b"a", ALICE, 0), 100, 0, 500);
    }

    // Un token già in vendita è del deposito: non si può mettere in vendita due volte.
    #[test]
    #[expected_failure(abort_code = 6, location = maison_market::house)]
    fun cannot_list_twice() {
        let (t, _) = listed();
        exchange::list(&sig(ALICE), t, 1, 0, 500);
    }

    #[test]
    #[expected_failure(abort_code = 6, location = maison_market::exchange)]
    fun cannot_list_with_expiry_in_the_past() {
        start();
        exchange::list(&sig(ALICE), mint(b"a", ALICE, 0), 100, 1000, 500);
    }

    #[test]
    #[expected_failure(abort_code = 7, location = maison_market::exchange)]
    fun cannot_buy_own_listing() {
        let (_, l) = listed();
        fund(ALICE, 100000);
        exchange::buy(&sig(ALICE), l, 10000);
    }

    #[test]
    #[expected_failure]    // il framework rifiuta il prelievo: saldo insufficiente
    fun cannot_buy_without_funds() {
        let (_, l) = listed();
        fund(CAROL, 9999);
        exchange::buy(&sig(CAROL), l, 10000);
    }

    #[test]
    fun buy_one_second_before_expiry() {
        start();
        fund(BOB, 100);
        let t = mint(b"a", ALICE, 0);
        exchange::list(&sig(ALICE), t, 100, 2000, 500);
        at(1999);
        exchange::buy(&sig(BOB), exchange::last_listing(), 100);
        assert!(owner_of(t) == BOB, 0);
    }

    #[test]
    #[expected_failure(abort_code = 5, location = maison_market::exchange)]
    fun cannot_buy_at_exact_expiry() {
        start();
        fund(BOB, 100);
        exchange::list(&sig(ALICE), mint(b"a", ALICE, 0), 100, 2000, 500);
        at(2000);
        exchange::buy(&sig(BOB), exchange::last_listing(), 100);
    }

    #[test]
    fun seller_cancels_and_gets_token_back() {
        let (t, l) = listed();
        exchange::cancel(&sig(ALICE), l);
        assert!(owner_of(t) == ALICE && !exchange::is_listing(l) && !object::is_object(l), 0);
    }

    #[test]
    #[expected_failure(abort_code = 2, location = maison_market::exchange)]
    fun cannot_buy_after_cancel() {
        let (_, l) = listed();
        exchange::cancel(&sig(ALICE), l);
        exchange::buy(&sig(BOB), l, 10000);
    }

    #[test]
    #[expected_failure(abort_code = 3, location = maison_market::exchange)]
    fun stranger_cannot_cancel() {
        let (_, l) = listed();
        exchange::cancel(&sig(BOB), l);
    }

    // Senza scadenza un estraneo non può mai annullare, per quanto tempo passi.
    #[test]
    #[expected_failure(abort_code = 3, location = maison_market::exchange)]
    fun stranger_cannot_cancel_listing_without_expiry_ever() {
        let (_, l) = listed();
        at(999999999);
        exchange::cancel(&sig(BOB), l);
    }

    // Dopo la scadenza chiunque può chiudere: il token torna comunque alla venditrice.
    #[test]
    fun anyone_closes_expired_listing_token_goes_to_seller() {
        start();
        let t = mint(b"a", ALICE, 0);
        exchange::list(&sig(ALICE), t, 100, 2000, 500);
        at(2000);
        exchange::cancel(&sig(BOB), exchange::last_listing());
        assert!(owner_of(t) == ALICE, 0);
    }

    #[test]
    fun seller_changes_price() {
        let (_, l) = listed();
        exchange::set_price(&sig(ALICE), l, 20000, 500);
        exchange::buy(&sig(BOB), l, 20000);
        assert!(bal(drawer(b"a")) == 1000 && bal(FEE) == 500 && bal(ALICE) == 18500, 0);
    }

    // La venditrice alza il prezzo un attimo prima: l'acquisto fallisce, non costa di più.
    #[test]
    #[expected_failure(abort_code = 4, location = maison_market::exchange)]
    fun price_raised_before_buy_fails_the_buy() {
        let (_, l) = listed();
        exchange::set_price(&sig(ALICE), l, 99999, 500);
        exchange::buy(&sig(BOB), l, 10000);
    }

    #[test]
    #[expected_failure(abort_code = 3, location = maison_market::exchange)]
    fun stranger_cannot_change_price() {
        let (_, l) = listed();
        exchange::set_price(&sig(BOB), l, 1, 500);
    }

    #[test]
    #[expected_failure(abort_code = 1, location = maison_market::exchange)]
    fun cannot_change_price_to_zero() {
        let (_, l) = listed();
        exchange::set_price(&sig(ALICE), l, 0, 500);
    }

    #[test]
    fun price_of_one_octa_goes_all_to_seller() {
        start_with_fee(500);
        fund(BOB, 1);
        let t = mint(b"a", ALICE, 750);
        exchange::list(&sig(ALICE), t, 1, 0, 500);
        exchange::buy(&sig(BOB), exchange::last_listing(), 1);
        assert!(bal(ALICE) == 1 && bal(drawer(b"a")) == 0 && bal(FEE) == 0 && owner_of(t) == BOB, 0);
    }

    // =====================================================================
    // B. Il token in deposito non esce se non per la via giusta
    // =====================================================================

    // La venditrice è "proprietaria" dell'oggetto-deposito, ma col trasferimento spento non può
    // riprendersi il token scavalcando l'inserzione: ENO_UNGATED_TRANSFERS.
    #[test]
    #[expected_failure(abort_code = 0x50003, location = aptos_framework::object)]
    fun seller_cannot_pull_token_out_of_escrow() {
        let (t, _) = listed();
        object::transfer(&sig(ALICE), t, ALICE);
    }

    #[test]
    #[expected_failure(abort_code = 0x50003, location = aptos_framework::object)]
    fun seller_cannot_move_the_escrow_object() {
        let (_, l) = listed();
        object::transfer_call(&sig(ALICE), l, BOB);
    }

    #[test]
    #[expected_failure(abort_code = 0x50003, location = aptos_framework::object)]
    fun admin_cannot_pull_token_out_of_escrow() {
        let (t, _) = listed();
        object::transfer(&sig(@maison_market), t, @maison_market);
    }

    #[test]
    #[expected_failure(abort_code = 0x50003, location = aptos_framework::object)]
    fun stranger_cannot_pull_token_out_of_escrow() {
        let (t, _) = listed();
        object::transfer(&sig(BOB), t, BOB);
    }

    // =====================================================================
    // E. Offerte   (royalty: sezione G; eliminazione di un'opera: sezione H)
    // =====================================================================

    // Bob offre 10.000 fino a 2000 per l'opera di Alice (royalty 5%, commissione 2,5%).
    fun offered(): (object::Object<token::Token>, address) {
        start_with_fee(250);
        fund(BOB, 100000);
        let t = mint(b"a", ALICE, 250);
        exchange::make_offer(&sig(BOB), t, 10000, 2000);
        (t, exchange::last_offer())
    }

    #[test]
    fun offer_and_accept() {
        let (t, o) = offered();
        assert!(bal(BOB) == 90000 && bal(o) == 10000, 0);  // gli APT sono nell'oggetto dell'offerta
        let (tok, buyer, amount, expires) = exchange::offer_info(o);
        assert!(tok == object::object_address(&t) && buyer == BOB && amount == 10000 && expires == 2000, 1);
        exchange::accept_offer(&sig(ALICE), o, 9250);
        assert!(owner_of(t) == BOB, 2);
        assert!(bal(drawer(b"a")) == 500 && bal(FEE) == 250 && bal(ALICE) == 9250 && bal(o) == 0, 3);
        assert!(!exchange::is_offer(o) && !object::is_object(o), 4);
    }

    #[test]
    fun buyer_withdraws_offer() {
        let (_, o) = offered();
        exchange::cancel_offer(&sig(BOB), o);
        assert!(bal(BOB) == 100000 && bal(o) == 0 && !exchange::is_offer(o), 0);
    }

    #[test]
    #[expected_failure(abort_code = 10, location = maison_market::exchange)]
    fun stranger_cannot_cancel_live_offer() {
        let (_, o) = offered();
        exchange::cancel_offer(&sig(CAROL), o);
    }

    // Nemmeno la proprietaria del token può toccare gli APT dell'offerta senza cedere il token.
    #[test]
    #[expected_failure(abort_code = 10, location = maison_market::exchange)]
    fun token_owner_cannot_cancel_live_offer() {
        let (_, o) = offered();
        exchange::cancel_offer(&sig(ALICE), o);
    }

    // Dopo la scadenza chiunque può chiudere l'offerta: gli APT tornano a chi li ha offerti.
    #[test]
    fun anyone_closes_expired_offer_funds_go_to_buyer() {
        let (_, o) = offered();
        at(2000);
        exchange::cancel_offer(&sig(CAROL), o);
        assert!(bal(BOB) == 100000 && bal(CAROL) == 0, 0);
    }

    #[test]
    fun accept_one_second_before_expiry() {
        let (t, o) = offered();
        at(1999);
        exchange::accept_offer(&sig(ALICE), o, 0);
        assert!(owner_of(t) == BOB, 0);
    }

    #[test]
    #[expected_failure(abort_code = 5, location = maison_market::exchange)]
    fun cannot_accept_at_exact_expiry() {
        let (_, o) = offered();
        at(2000);
        exchange::accept_offer(&sig(ALICE), o, 0);
    }

    #[test]
    #[expected_failure(abort_code = 11, location = maison_market::exchange)]
    fun non_owner_cannot_accept_offer() {
        let (_, o) = offered();
        exchange::accept_offer(&sig(CAROL), o, 0);
    }

    // Token in vendita = nel deposito: l'offerta non si può accettare finché non si annulla.
    #[test]
    #[expected_failure(abort_code = 11, location = maison_market::exchange)]
    fun cannot_accept_offer_while_token_is_listed() {
        let (t, o) = offered();
        exchange::list(&sig(ALICE), t, 50000, 0, 500);
        exchange::accept_offer(&sig(ALICE), o, 0);
    }

    #[test]
    #[expected_failure(abort_code = 9, location = maison_market::exchange)]
    fun cannot_accept_twice() {
        let (_, o) = offered();
        exchange::accept_offer(&sig(ALICE), o, 0);
        exchange::accept_offer(&sig(ALICE), o, 0);
    }

    // Accettata l'offerta, chi ha offerto non può anche riprendersi gli APT.
    #[test]
    #[expected_failure(abort_code = 9, location = maison_market::exchange)]
    fun cannot_cancel_after_accept() {
        let (_, o) = offered();
        exchange::accept_offer(&sig(ALICE), o, 0);
        exchange::cancel_offer(&sig(BOB), o);
    }

    #[test]
    #[expected_failure(abort_code = 9, location = maison_market::exchange)]
    fun cannot_accept_after_cancel() {
        let (_, o) = offered();
        exchange::cancel_offer(&sig(BOB), o);
        exchange::accept_offer(&sig(ALICE), o, 0);
    }

    #[test]
    #[expected_failure(abort_code = 12, location = maison_market::exchange)]
    fun accept_fails_below_min_proceeds() {
        let (_, o) = offered();
        exchange::accept_offer(&sig(ALICE), o, 9251);
    }

    // La Casa alza la commissione un attimo prima dell'accettazione: min_proceeds protegge.
    #[test]
    #[expected_failure(abort_code = 12, location = maison_market::exchange)]
    fun fee_raised_before_accept_is_caught_by_min_proceeds() {
        let (_, o) = offered();
        house::set_fee(&sig(@maison_market), 500);
        exchange::accept_offer(&sig(ALICE), o, 9250);
    }

    #[test]
    #[expected_failure(abort_code = 1, location = maison_market::exchange)]
    fun cannot_offer_zero() {
        start();
        exchange::make_offer(&sig(BOB), mint(b"a", ALICE, 0), 0, 2000);
    }

    #[test]
    #[expected_failure(abort_code = 6, location = maison_market::exchange)]
    fun cannot_offer_already_expired() {
        start();
        fund(BOB, 100);
        exchange::make_offer(&sig(BOB), mint(b"a", ALICE, 0), 100, 1000);
    }

    #[test]
    #[expected_failure]    // saldo insufficiente: l'offerta non nasce
    fun cannot_offer_more_than_balance() {
        start();
        fund(BOB, 100);
        exchange::make_offer(&sig(BOB), mint(b"a", ALICE, 0), 101, 2000);
    }

    // Bob riceve l'opera per altra via e poi prova ad accettare la propria offerta.
    #[test]
    #[expected_failure(abort_code = 7, location = maison_market::exchange)]
    fun cannot_accept_own_offer() {
        let (t, o) = offered();
        object::transfer(&sig(ALICE), t, BOB);
        exchange::accept_offer(&sig(BOB), o, 0);
    }

    // Chi ha offerto non può riprendersi gli APT dal deposito dell'offerta lasciandola in piedi
    // (un'offerta "vuota" che inganna chi la vede): l'unica via è ritirarla.
    #[test]
    #[expected_failure(abort_code = 0x50008, location = aptos_framework::fungible_asset)]
    fun buyer_cannot_drain_own_offer() {
        let (_, o) = offered();
        let apt = object::address_to_object<aptos_framework::fungible_asset::Metadata>(@0xa);
        let store = aptos_framework::primary_fungible_store::primary_store(o, apt);
        aptos_framework::dispatchable_fungible_asset::transfer(
            &sig(BOB), store, aptos_framework::primary_fungible_store::ensure_primary_store_exists(BOB, apt), 10000);
    }

    // L'oggetto dell'offerta non è di nessuno e non si può spostare.
    #[test]
    #[expected_failure(abort_code = 0x50003, location = aptos_framework::object)]
    fun offer_object_cannot_be_moved() {
        let (_, o) = offered();
        object::transfer_call(&sig(BOB), o, CAROL);
    }

    // Due offerte sullo stesso token sono indipendenti: accettata una, l'altra si ritira intera.
    #[test]
    fun two_offers_are_independent() {
        let (t, o1) = offered();
        fund(CAROL, 30000);
        exchange::make_offer(&sig(CAROL), t, 30000, 3000);
        let o2 = exchange::last_offer();
        exchange::accept_offer(&sig(ALICE), o2, 0);
        assert!(owner_of(t) == CAROL && bal(o1) == 10000, 0);
        exchange::cancel_offer(&sig(BOB), o1);
        assert!(bal(BOB) == 100000, 1);
    }

    // APT mandati per sbaglio all'oggetto dell'offerta non cambiano i conti: si paga l'offerta.
    #[test]
    fun stray_apt_in_offer_does_not_change_the_math() {
        let (_, o) = offered();
        fund(CAROL, 777);
        aptos_account::transfer(&sig(CAROL), o, 777);
        exchange::accept_offer(&sig(ALICE), o, 0);
        assert!(bal(ALICE) == 9250 && bal(drawer(b"a")) == 500 && bal(FEE) == 250 && bal(o) == 777, 0);
    }

    // =====================================================================
    // F. Pausa: ferma le azioni nuove, mai le uscite
    // =====================================================================

    fun pause() { house::set_paused(&sig(@maison_market), true) }

    #[test]
    #[expected_failure(abort_code = 5, location = maison_market::house)]
    fun paused_no_new_listing() {
        start();
        pause();
        exchange::list(&sig(ALICE), mint(b"a", ALICE, 0), 100, 0, 500);
    }

    #[test]
    #[expected_failure(abort_code = 5, location = maison_market::house)]
    fun paused_no_buy() {
        let (_, l) = listed();
        pause();
        exchange::buy(&sig(BOB), l, 10000);
    }

    #[test]
    #[expected_failure(abort_code = 5, location = maison_market::house)]
    fun paused_no_price_change() {
        let (_, l) = listed();
        pause();
        exchange::set_price(&sig(ALICE), l, 5, 500);
    }

    #[test]
    #[expected_failure(abort_code = 5, location = maison_market::house)]
    fun paused_no_new_offer() {
        start();
        fund(BOB, 100);
        let t = mint(b"a", ALICE, 0);
        pause();
        exchange::make_offer(&sig(BOB), t, 100, 2000);
    }

    #[test]
    #[expected_failure(abort_code = 5, location = maison_market::house)]
    fun paused_no_accept_offer() {
        let (_, o) = offered();
        pause();
        exchange::accept_offer(&sig(ALICE), o, 0);
    }

    #[test]
    fun paused_exits_stay_open() {
        let (t, l) = listed();
        fund(CAROL, 500);
        let t2 = mint(b"b", ALICE, 0);
        exchange::make_offer(&sig(CAROL), t2, 500, 2000);
        let o = exchange::last_offer();
        pause();
        exchange::cancel(&sig(ALICE), l);                  // il token torna
        exchange::cancel_offer(&sig(CAROL), o);            // gli APT tornano
        assert!(owner_of(t) == ALICE && bal(CAROL) == 500, 0);
    }

    #[test]
    fun unpaused_market_works_again() {
        let (t, l) = listed();
        pause();
        house::set_paused(&sig(@maison_market), false);
        exchange::buy(&sig(BOB), l, 10000);
        assert!(owner_of(t) == BOB, 0);
    }

    // =====================================================================
    // G. Solo opere Maison.apt
    // =====================================================================

    // Un token di un'altra collezione (anche con lo stesso nome) non entra nel mercato.
    #[test]
    #[expected_failure(abort_code = 8, location = maison_market::house)]
    fun foreign_token_cannot_be_listed() {
        start();
        exchange::list(&sig(ALICE), foreign_token(ALICE), 100, 0, 500);
    }

    #[test]
    #[expected_failure(abort_code = 8, location = maison_market::house)]
    fun foreign_token_cannot_receive_offers() {
        start();
        fund(BOB, 100);
        exchange::make_offer(&sig(BOB), foreign_token(ALICE), 100, 2000);
    }

    // La royalty pagata dal mercato arriva nel cassetto dell'opera, e da lì lo studio la divide:
    // 2,5% alla Maison, la parte del creatore (qui 2,5%) a chi ha commissionato l'opera.
    #[test]
    fun royalty_lands_in_the_drawer_and_studio_splits_it() {
        let (_, l) = listed();
        exchange::buy(&sig(BOB), l, 10000);
        assert!(bal(drawer(b"a")) == 500 && object::is_object(drawer(b"a")), 0);
        studio::withdraw_royalties(&sig(ALICE), std::string::utf8(b"a"), apt());   // studio v5: ritira solo il titolare
        assert!(bal(drawer(b"a")) == 0 && bal(@maison) == 250 && bal(ALICE) == 9250 + 250, 1);
    }

    // =====================================================================
    // H. Eliminare un'opera (studio::burn): solo il proprietario diretto. Un'opera in deposito
    //    è del deposito, quindi mentre è in vendita o all'asta NESSUNO può eliminarla.
    // =====================================================================

    #[test]
    #[expected_failure(abort_code = 9, location = maison::studio)]
    fun seller_cannot_burn_a_listed_artwork() {
        let (t, _) = listed();
        studio::burn(&sig(ALICE), object::object_address(&t));
    }

    // La proprietaria elimina un'opera (non in vendita) su cui c'è un'offerta: gli APT
    // dell'offerta si ritirano sempre.
    #[test]
    fun offer_on_burned_artwork_can_be_withdrawn() {
        let (t, o) = offered();
        studio::burn(&sig(ALICE), object::object_address(&t));
        exchange::cancel_offer(&sig(BOB), o);
        assert!(bal(BOB) == 100000 && !object::is_object(o), 0);
    }

}
