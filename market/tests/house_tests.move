// La Casa del mercato: conti (royalty + commissione), amministrazione, pausa.
#[test_only]
module maison_market::house_tests {
    use aptos_framework::event;
    use maison_market::exchange;
    use maison_market::fixtures::{start, start_with_fee, sig, fund, bal, mint, drawer};
    use maison_market::house;

    const U64_MAX: u64 = 18446744073709551615;
    const ALICE: address = @0xA11CE;
    const BOB: address = @0xB0B;

    // ---------- conti ----------

    #[test]
    fun split_normal() {
        // 5% di royalty, 2,5% di commissione su 10.000
        let (r, f, s) = house::split(10000, 500, 10000, 250);
        assert!(r == 500 && f == 250 && s == 9250, 0);
    }

    #[test]
    fun split_rounds_down_in_favor_of_seller() {
        // 999 * 5% = 49,95 -> 49; 999 * 2,5% = 24,975 -> 24; il resto al venditore
        let (r, f, s) = house::split(999, 500, 10000, 250);
        assert!(r == 49 && f == 24 && s == 926, 0);
        assert!(r + f + s == 999, 1);
    }

    #[test]
    fun split_one_octa() {
        // Su 1 octa royalty e commissione arrotondano a zero: tutto al venditore.
        let (r, f, s) = house::split(1, 1000, 10000, 500);
        assert!(r == 0 && f == 0 && s == 1, 0);
        // Royalty al 100%: l'octa va al beneficiario, la commissione non può superare il resto.
        let (r, f, s) = house::split(1, 1, 1, 500);
        assert!(r == 1 && f == 0 && s == 0, 1);
    }

    #[test]
    fun split_u64_max_no_overflow() {
        let (r, f, s) = house::split(U64_MAX, 1000, 10000, 500);
        assert!(r == U64_MAX / 10, 0);
        assert!(f == U64_MAX / 20, 1);
        assert!((r as u128) + (f as u128) + (s as u128) == (U64_MAX as u128), 2);
    }

    #[test]
    fun split_full_royalty_plus_max_fee_never_exceeds_price() {
        // Royalty 100% + commissione 5%: la royalty prende tutto, la commissione zero.
        let (r, f, s) = house::split(U64_MAX, 10000, 10000, 500);
        assert!(r == U64_MAX && f == 0 && s == 0, 0);
        // Royalty 98% + commissione 5%: la commissione si ferma a quel che resta (2%).
        let (r, f, s) = house::split(10000, 9800, 10000, 500);
        assert!(r == 9800 && f == 200 && s == 0, 1);
    }

    #[test]
    fun split_strange_royalty_fractions() {
        // Denominatore zero = nessuna royalty; numeratore enorme = al più il prezzo.
        let (r, _, s) = house::split(1000, 5, 0, 0);
        assert!(r == 0 && s == 1000, 0);
        let (r, f, s) = house::split(1000, U64_MAX, 1, 500);
        assert!(r == 1000 && f == 0 && s == 0, 1);
        let (r, f, s) = house::split(U64_MAX, U64_MAX, U64_MAX, 500);
        assert!(r == U64_MAX && f == 0 && s == 0, 2);
    }

    #[test]
    fun split_always_sums_to_price() {
        let prices = vector[0, 1, 2, 3, 7, 39, 40, 41, 99, 101, 9999, 10001, 123456789, U64_MAX - 1, U64_MAX];
        let roys = vector[0, 1, 250, 333, 1000, 9999, 10000];
        let fees = vector[0, 1, 250, 499, 500];
        let i = 0;
        while (i < prices.length()) {
            let j = 0;
            while (j < roys.length()) {
                let k = 0;
                while (k < fees.length()) {
                    let p = prices[i];
                    let (r, f, s) = house::split(p, roys[j], 10000, fees[k]);
                    assert!((r as u128) + (f as u128) + (s as u128) == (p as u128), i * 100 + j * 10 + k);
                    k += 1;
                };
                j += 1;
            };
            i += 1;
        };
    }

    #[test]
    fun quote_reads_token_royalty_and_fee() {
        start_with_fee(250);
        let t = mint(b"a", ALICE, 250);
        let (payee, r, f, s) = house::quote(t, 10000);
        // 2,5% della Maison + 2,5% del creatore, al cassetto dell'opera
        assert!(payee == drawer(b"a") && r == 500 && f == 250 && s == 9250, 0);
        // Il creatore non ha chiesto nulla per sé: resta il 2,5% della Maison.
        let t0 = mint(b"b", ALICE, 0);
        let (payee, r, f, s) = house::quote(t0, 10000);
        assert!(payee == drawer(b"b") && r == 250 && f == 250 && s == 9500, 1);
    }

    // ---------- commissione ----------

    // Senza toccare nulla dopo la pubblicazione: una vendita paga l'1% all'amministratore.
    #[test]
    fun initial_fee_is_charged_on_a_sale() {
        start();
        fund(BOB, 10000);
        let t = mint(b"a", ALICE, 250);
        exchange::list(&sig(ALICE), t, 10000, 0, 500);
        exchange::buy(&sig(BOB), exchange::last_listing(), 10000);
        assert!(bal(@maison_market) == 100 && bal(drawer(b"a")) == 500 && bal(ALICE) == 9400, 0);
    }

    #[test]
    fun fee_starts_at_one_percent_paid_to_admin() {
        start();
        assert!(house::fee_bps() == 100 && house::fee_address() == @maison_market, 0);
        assert!(house::admin() == @maison_market && !house::paused(), 1);
    }

    #[test]
    fun fee_at_cap_is_allowed() {
        start();
        house::set_fee(&sig(@maison_market), 500);
        assert!(house::fee_bps() == 500, 0);
        assert!(event::emitted_events<house::FeeChanged>().length() == 1, 1);
    }

    #[test]
    #[expected_failure(abort_code = 3, location = maison_market::house)]
    fun fee_above_cap_fails() {
        start();
        house::set_fee(&sig(@maison_market), 501);
    }

    #[test]
    #[expected_failure(abort_code = 1, location = maison_market::house)]
    fun stranger_cannot_set_fee() {
        start();
        house::set_fee(&sig(BOB), 100);
    }

    #[test]
    #[expected_failure(abort_code = 1, location = maison_market::house)]
    fun stranger_cannot_set_fee_address() {
        start();
        house::set_fee_address(&sig(BOB), BOB);
    }

    #[test]
    #[expected_failure(abort_code = 4, location = maison_market::house)]
    fun fee_address_cannot_be_reserved_0x1() {
        start();
        house::set_fee_address(&sig(@maison_market), @0x1);
    }

    #[test]
    #[expected_failure(abort_code = 4, location = maison_market::house)]
    fun fee_address_cannot_be_zero() {
        start();
        house::set_fee_address(&sig(@maison_market), @0x0);
    }

    // La commissione alzata dopo NON tocca un'inserzione già aperta.
    #[test]
    fun fee_raised_later_does_not_touch_open_listing() {
        start_with_fee(0);
        fund(BOB, 10000);
        let t = mint(b"a", ALICE, 0);
        exchange::list(&sig(ALICE), t, 10000, 0, 500);
        house::set_fee(&sig(@maison_market), 500);
        exchange::buy(&sig(BOB), exchange::last_listing(), 10000);
        // royalty 2,5% = 250, commissione 0 (quella della nascita)
        assert!(bal(ALICE) == 9750 && bal(@0xFEE) == 0 && bal(drawer(b"a")) == 250, 0);
    }

    // ...e quella abbassata dopo nemmeno: valgono i patti della nascita.
    #[test]
    fun fee_lowered_later_does_not_touch_open_listing() {
        start_with_fee(500);
        fund(BOB, 10000);
        let t = mint(b"a", ALICE, 0);
        exchange::list(&sig(ALICE), t, 10000, 0, 500);
        house::set_fee(&sig(@maison_market), 0);
        exchange::buy(&sig(BOB), exchange::last_listing(), 10000);
        assert!(bal(ALICE) == 9250 && bal(@0xFEE) == 500 && bal(drawer(b"a")) == 250, 0);
    }

    // ---------- passaggio di consegne ----------

    #[test]
    fun admin_two_step_transfer() {
        start();
        house::offer_admin(&sig(@maison_market), BOB);
        assert!(house::admin() == @maison_market, 0);    // finché non accetta, non cambia nulla
        house::accept_admin(&sig(BOB));
        assert!(house::admin() == BOB, 1);
        house::set_fee(&sig(BOB), 100);
    }

    #[test]
    #[expected_failure(abort_code = 2, location = maison_market::house)]
    fun wrong_address_cannot_accept_admin() {
        start();
        house::offer_admin(&sig(@maison_market), BOB);
        house::accept_admin(&sig(ALICE));
    }

    #[test]
    #[expected_failure(abort_code = 2, location = maison_market::house)]
    fun nobody_can_accept_without_offer() {
        start();
        house::accept_admin(&sig(BOB));
    }

    #[test]
    #[expected_failure(abort_code = 2, location = maison_market::house)]
    fun accept_admin_works_once() {
        start();
        house::offer_admin(&sig(@maison_market), BOB);
        house::accept_admin(&sig(BOB));
        house::accept_admin(&sig(BOB));
    }

    #[test]
    #[expected_failure(abort_code = 1, location = maison_market::house)]
    fun old_admin_loses_power() {
        start();
        house::offer_admin(&sig(@maison_market), BOB);
        house::accept_admin(&sig(BOB));
        house::set_fee(&sig(@maison_market), 100);
    }

    #[test]
    #[expected_failure(abort_code = 1, location = maison_market::house)]
    fun stranger_cannot_offer_admin() {
        start();
        house::offer_admin(&sig(BOB), BOB);
    }

    // ---------- pausa ----------

    #[test]
    fun pause_toggles_with_event_and_view() {
        start();
        house::set_paused(&sig(@maison_market), true);
        assert!(house::paused(), 0);
        house::set_paused(&sig(@maison_market), false);
        assert!(!house::paused(), 1);
        assert!(event::emitted_events<house::PausedChanged>().length() == 2, 2);
    }

    #[test]
    #[expected_failure(abort_code = 1, location = maison_market::house)]
    fun stranger_cannot_pause() {
        start();
        house::set_paused(&sig(BOB), true);
    }

    // ---------- deposito ----------

    // ---------- la commissione e il passaggio di consegne ----------

    // Se la commissione la incassava il vecchio amministratore, passa al nuovo insieme
    // all'amministrazione: non continua ad andare a un wallet dismesso.
    #[test]
    fun fee_follows_admin_when_it_was_the_admin() {
        start();
        fund(BOB, 10000);
        let t = mint(b"a", ALICE, 0);
        exchange::list(&sig(ALICE), t, 10000, 0, 500);
        house::offer_admin(&sig(@maison_market), @0xAD2);
        assert!(house::fee_address() == @maison_market, 0);   // finché non accetta, non cambia nulla
        house::accept_admin(&sig(@0xAD2));
        assert!(house::fee_address() == @0xAD2, 1);
        assert!(event::emitted_events<house::FeeAddressChanged>().length() == 1, 2);
        // Anche un'inserzione aperta prima del passaggio paga il nuovo amministratore.
        exchange::buy(&sig(BOB), exchange::last_listing(), 10000);
        assert!(bal(@0xAD2) == 100 && bal(@maison_market) == 0, 3);
    }

    // Se era stato scelto un indirizzo a parte (una cassa), resta quello.
    #[test]
    fun separate_fee_address_does_not_follow_admin() {
        start_with_fee(100);                                  // incassa 0xFEE
        house::offer_admin(&sig(@maison_market), @0xAD2);
        house::accept_admin(&sig(@0xAD2));
        assert!(house::fee_address() == @0xFEE && house::admin() == @0xAD2, 0);
        assert!(event::emitted_events<house::FeeAddressChanged>().length() == 1, 1);   // solo quello di set_fee_address
    }

    // Il vecchio amministratore non può più riportare la commissione a sé.
    #[test]
    #[expected_failure(abort_code = 1, location = maison_market::house)]
    fun old_admin_cannot_take_the_fee_back() {
        start();
        house::offer_admin(&sig(@maison_market), @0xAD2);
        house::accept_admin(&sig(@0xAD2));
        house::set_fee_address(&sig(@maison_market), @maison_market);
    }

    // Due passaggi di fila: la commissione segue ogni volta.
    #[test]
    fun fee_follows_through_two_handovers() {
        start();
        house::offer_admin(&sig(@maison_market), @0xAD2);
        house::accept_admin(&sig(@0xAD2));
        house::offer_admin(&sig(@0xAD2), @0xAD3);
        house::accept_admin(&sig(@0xAD3));
        assert!(house::fee_address() == @0xAD3 && house::admin() == @0xAD3, 0);
    }
}
