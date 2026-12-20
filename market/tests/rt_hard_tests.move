// RED TEAM "hard" del 19 dic (studio v6 + mercato v7). Ogni test PASSA e mostra un esito sbagliato
// (o, dove detto, una cosa che ha retto). Niente correzioni ai contratti: solo prove.
// Rapporto: Desktop/verses/reports/hard-19dic-contratti.md

// Una "scatola" qualunque che chiunque può pubblicare su Aptos: un oggetto trasferibile con il suo
// ExtendRef, che firma per conto di chi lo possiede. Serve a mostrare che il diritto di royalty (e
// l'opera) si possono tenere dentro un oggetto e passare di mano senza buy_right.
#[test_only]
module maison_market::rt_hard_box {
    use std::signer;
    use std::string::String;
    use aptos_framework::aptos_account;
    use aptos_framework::coin;
    use aptos_framework::aptos_coin::AptosCoin;
    use aptos_framework::fungible_asset::Metadata;
    use aptos_framework::object::{Self, ExtendRef, ObjectCore};
    use maison::studio;

    struct Box has key { extend: ExtendRef }

    public fun new(owner: &signer): address {
        let cref = object::create_object(signer::address_of(owner));
        let s = object::generate_signer(&cref);
        move_to(&s, Box { extend: object::generate_extend_ref(&cref) });
        signer::address_of(&s)
    }

    fun box_signer(owner: &signer, b: address): signer acquires Box {
        assert!(object::owner(object::address_to_object<ObjectCore>(b)) == signer::address_of(owner), 1);
        object::generate_signer_for_extending(&borrow_global<Box>(b).extend)
    }

    public fun buy_right(owner: &signer, b: address, id: String, price: u64) acquires Box {
        studio::buy_right(&box_signer(owner, b), id, price)
    }

    // Ritira la quota del titolare (la scatola) e la gira a chi possiede la scatola adesso.
    public fun collect(owner: &signer, b: address, id: String) acquires Box {
        let s = box_signer(owner, b);
        studio::withdraw_royalties(&s, id, object::address_to_object<Metadata>(@0xa));
        let amt = coin::balance<AptosCoin>(b);
        aptos_account::transfer(&s, signer::address_of(owner), amt);
    }

    public fun burn(owner: &signer, b: address, token: address) acquires Box {
        studio::burn(&box_signer(owner, b), token)
    }
}

#[test_only]
module maison_market::rt_hard_tests {
    use std::option;
    use std::string::utf8;
    use aptos_framework::aptos_account;
    use aptos_framework::object::{Self, ObjectCore};
    use maison::studio;
    use maison_market::auction;
    use maison_market::exchange;
    use maison_market::rt_hard_box;
    use maison_market::fixtures::{start_with_fee, sig, fund, bal, at, mint, owner_of, drawer, apt};

    const ALICE: address = @0xA11CE;       // creatrice / venditrice
    const BOB: address = @0xB0B;           // compratore onesto
    const CAROL: address = @0xCA201;
    const MALLORY: address = @0x3A11;      // complice / attaccante
    const ADMIN: address = @0xCAFE;        // amministratore dello studio (@maison nei test)
    const DEAD: address = @0xffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff;
    const APT: u64 = 100000000;
    const MIN_RIGHT: u64 = 10000000;       // 0,1 APT
    const START: u64 = 2000;
    const END: u64 = 2000 + 3600;

    fun core(t: address): object::Object<ObjectCore> { object::address_to_object<ObjectCore>(t) }

    fun holder(id: vector<u8>): address {
        let (_, _, _, _, h) = studio::royalty_info(utf8(id));
        h
    }

    // =====================================================================
    // H1 (MEDIA, residuo del #3 del red team esterno). La regola v6 "chi possiede l'opera non la
    // elimina se il diritto è di un altro" protegge solo da studio::burn. 0x1::object::transfer
    // dell'opera a 0x0 (o a 0xfff...f, o al cassetto) è libero: l'opera non si vende più, il
    // diritto non rende più nulla. Il venditore lo fa DAVANTI alla compera: buy_right non guarda
    // se l'opera è ancora viva e vendibile, quindi il compratore paga il prezzo pieno.
    // =====================================================================
    #[test]
    fun rt_hard_right_sold_then_artwork_killed_by_plain_transfer() {
        start_with_fee(100);
        let t = mint(b"a", ALICE, 1000);                     // 10% creatore + 2,5% Maison
        studio::list_right(&sig(ALICE), utf8(b"a"), 50 * APT);
        // davanti alla compera di Bob: l'opera va a 0x0 (nessuno potrà mai firmare per 0x0)
        object::transfer(&sig(ALICE), t, @0x0);
        fund(BOB, 50 * APT);
        studio::buy_right(&sig(BOB), utf8(b"a"), 50 * APT); // passa: l'opera "vive" per lo studio
        assert!(holder(b"a") == BOB && bal(ALICE) == 50 * APT - APT / 2, 0);
        assert!(studio::is_artwork(object::object_address(&t)), 1);
        assert!(option::is_none(&studio::burned_token(utf8(b"a"))), 2);
        assert!(owner_of(t) == @0x0, 3);
        // nessuno può più eliminarla, venderla o metterla nel mercato: il diritto non rende più
        assert!(!studio::can_burn(object::object_address(&t), ALICE), 4);
        assert!(!studio::can_burn(object::object_address(&t), BOB), 5);
    }

    // Stessa cosa DOPO la vendita, con la "soffitta" del framework (0xfff...f): v6 ha chiuso burn ma
    // non questa porta. Le royalty future di Bob spariscono senza di lui.
    #[test]
    fun rt_hard_after_sale_owner_buries_artwork_at_burn_address() {
        start_with_fee(100);
        let t = mint(b"a", ALICE, 1000);
        studio::list_right(&sig(ALICE), utf8(b"a"), MIN_RIGHT);
        fund(BOB, MIN_RIGHT);
        studio::buy_right(&sig(BOB), utf8(b"a"), MIN_RIGHT);
        object::transfer(&sig(ALICE), t, DEAD);
        assert!(owner_of(t) == DEAD && holder(b"a") == BOB, 0);
    }

    // Variante con guadagno: Alice vende il diritto, poi vende l'opera FUORI dal mercato
    // (object::transfer + pagamento a parte). Il token è vivo, ma al cassetto non arriva nulla:
    // Bob ha pagato il diritto e la vendita dopo non gli rende niente.
    #[test]
    fun rt_hard_right_sold_then_token_sold_otc_pays_nothing() {
        start_with_fee(100);
        let t = mint(b"a", ALICE, 1000);
        studio::list_right(&sig(ALICE), utf8(b"a"), 50 * APT);
        fund(BOB, 50 * APT);
        studio::buy_right(&sig(BOB), utf8(b"a"), 50 * APT);
        fund(CAROL, 1000 * APT);
        aptos_account::transfer(&sig(CAROL), ALICE, 1000 * APT);   // prezzo dell'opera, a parte
        object::transfer(&sig(ALICE), t, CAROL);
        assert!(owner_of(t) == CAROL && studio::is_artwork(object::object_address(&t)), 0);
        let (h, m) = studio::royalty_due(utf8(b"a"));
        assert!(h == 0 && m == 0, 1);                              // 0 al titolare, 0 alla Maison
        assert!(bal(ALICE) == 1000 * APT + 50 * APT - APT / 2, 2);
    }

    // =====================================================================
    // H2 (MEDIA). "Morte finta": lapide del framework (object::burn) + trasferimento a 0xfff...f.
    // Per chiunque guardi la catena l'opera è all'indirizzo dei bruciati (lo stesso NOBODY dello
    // studio), quindi il diritto sembra senza valore. Il titolare lo svende; il complice lo compra;
    // poi object::unburn (ramo "owner == BURN_ADDRESS") riporta l'opera alla proprietaria, viva e
    // vendibile nel mercato, con le royalty al complice.
    // =====================================================================
    #[test]
    fun rt_hard_fake_death_depresses_right_then_unburn() {
        start_with_fee(100);
        let t = mint(b"a", CAROL, 1000);                     // Carol creatrice, titolare del diritto
        object::transfer(&sig(CAROL), t, ALICE);              // Alice compra l'opera
        object::burn(&sig(ALICE), core(object::object_address(&t)));
        object::transfer(&sig(ALICE), t, DEAD);               // "morta" agli occhi di tutti
        assert!(owner_of(t) == DEAD, 0);
        // Carol, vedendola morta, svende il diritto al minimo; lo compra il complice di Alice
        studio::list_right(&sig(CAROL), utf8(b"a"), MIN_RIGHT);
        fund(MALLORY, MIN_RIGHT);
        studio::buy_right(&sig(MALLORY), utf8(b"a"), MIN_RIGHT);
        // resurrezione
        object::unburn(&sig(ALICE), core(object::object_address(&t)));
        assert!(owner_of(t) == ALICE && !object::is_burnt(t), 1);
        // e torna sul mercato: la royalty della vendita va al cassetto, cioè al complice
        exchange::list(&sig(ALICE), t, 1000 * APT, 0, 500);
        fund(BOB, 1000 * APT);
        exchange::buy(&sig(BOB), exchange::last_listing(), 1000 * APT);
        studio::withdraw_royalties(&sig(MALLORY), utf8(b"a"), apt());
        assert!(bal(MALLORY) == 100 * APT, 2);                // 10% di 1.000 APT per 0,1 APT
    }

    // =====================================================================
    // H3 (MEDIA). Commissione dell'1% e "niente regali" aggirati PER SEMPRE con un oggetto:
    // una scatola qualunque compra il diritto una volta (al minimo, riservato a lei), poi la
    // scatola passa di mano con object::transfer: zero commissione, nessun saldo del cassetto,
    // nessun evento RightSold. Chi ha la scatola ritira le royalty.
    // =====================================================================
    #[test]
    fun rt_hard_right_in_a_box_changes_hands_without_fee() {
        start_with_fee(100);
        mint(b"a", ALICE, 1000);
        let b = rt_hard_box::new(&sig(ALICE));
        fund(b, MIN_RIGHT);
        studio::list_right_to(&sig(ALICE), utf8(b"a"), MIN_RIGHT, b);
        rt_hard_box::buy_right(&sig(ALICE), b, utf8(b"a"), MIN_RIGHT);   // una volta: 0,001 APT
        assert!(holder(b"a") == b && bal(ADMIN) == MIN_RIGHT / 100, 0);
        // "vendita" a Carol per 500 APT fuori dallo studio: solo la scatola si sposta
        fund(CAROL, 500 * APT);
        aptos_account::transfer(&sig(CAROL), ALICE, 500 * APT);
        object::transfer(&sig(ALICE), core(b), CAROL);
        // royalty che arriva dopo: la prende Carol tramite la scatola
        fund(drawer(b"a"), 125 * APT);
        rt_hard_box::collect(&sig(CAROL), b, utf8(b"a"));
        assert!(bal(CAROL) == 100 * APT, 1);
        assert!(holder(b"a") == b, 2);                         // per lo studio non è cambiato niente
        assert!(bal(ADMIN) == MIN_RIGHT / 100 + 25 * APT, 3);  // Maison: 1% di 0,1 APT, niente sui 500
        // e Alice non può più ritirare né rivendere
        assert!(holder(b"a") != ALICE, 4);
    }

    // La stessa scatola che tiene anche l'opera può eliminarla (titolare == proprietario == scatola):
    // un contratto di deposito di terzi che compra il diritto ottiene il potere di burn.
    #[test]
    fun rt_hard_box_holding_token_and_right_can_burn() {
        start_with_fee(100);
        let t = mint(b"a", ALICE, 1000);
        let b = rt_hard_box::new(&sig(ALICE));
        fund(b, MIN_RIGHT);
        studio::list_right_to(&sig(ALICE), utf8(b"a"), MIN_RIGHT, b);
        rt_hard_box::buy_right(&sig(ALICE), b, utf8(b"a"), MIN_RIGHT);
        object::transfer(&sig(ALICE), t, b);
        assert!(studio::can_burn(object::object_address(&t), b), 0);
        object::transfer(&sig(ALICE), core(b), CAROL);         // la scatola cambia mano
        rt_hard_box::burn(&sig(CAROL), b, object::object_address(&t));
        assert!(!studio::is_artwork(object::object_address(&t)), 1);
    }

    // =====================================================================
    // H4 (BASSA). 1% aggirato in una transazione: vendita riservata al minimo + pagamento vero
    // a parte. Con list_right_to nessun cecchino può prendere il diritto al prezzo finto.
    // =====================================================================
    #[test]
    fun rt_hard_reserved_min_price_plus_side_payment() {
        start_with_fee(100);
        mint(b"a", ALICE, 1000);
        studio::list_right_to(&sig(ALICE), utf8(b"a"), MIN_RIGHT, BOB);
        fund(BOB, 300 * APT + MIN_RIGHT);
        aptos_account::transfer(&sig(BOB), ALICE, 300 * APT);  // prezzo vero, fuori dallo studio
        studio::buy_right(&sig(BOB), utf8(b"a"), MIN_RIGHT);
        assert!(holder(b"a") == BOB, 0);
        assert!(bal(ADMIN) == 100000, 1);                      // 0,001 APT invece di 3 APT
    }

    // =====================================================================
    // H5 (MEDIA). bid_up_to scrive il massimo in chiaro nella transazione. Un complice della
    // venditrice che la vede in attesa punta davanti a max - rilancio: la puntata di Bob sale al
    // massimo. Il complice è rimborsato subito (costo zero); la venditrice incassa il massimo.
    // =====================================================================
    #[test]
    fun rt_hard_bid_up_to_max_is_extracted_by_a_shill() {
        start_with_fee(250);
        fund(BOB, 100000);
        fund(MALLORY, 100000);
        let t = mint(b"a", ALICE, 0);
        auction::create(&sig(ALICE), t, 1000, 100, START, END, 300, 3600, 500);
        let a = auction::last_auction();
        at(START);
        // Bob: "1.000, fino a 5.000 se qualcuno rilancia". Mallory lo vede e lo precede.
        auction::bid(&sig(MALLORY), a, 4900);
        auction::bid_up_to(&sig(BOB), a, 1000, 5000);
        let (who, top) = auction::top_bid(a);
        assert!(who == BOB && top == 5000, 0);
        assert!(bal(MALLORY) == 100000, 1);                   // il complice non ha speso nulla
        at(END + 3600);
        auction::settle(a);
        assert!(bal(BOB) == 100000 - 5000 && owner_of(t) == BOB, 2);
        // Alice incassa 5.000 meno royalty 2,5% e commissione 2,5%: senza il complice sarebbe partito da 1.000
        assert!(bal(ALICE) == 5000 - 125 - 125, 3);
    }

    // =====================================================================
    // H6 (BASSA). Una vendita del diritto (riservata o no) non scade mai: è un'opzione gratuita.
    // Il compratore riservato aspetta che un'asta grande dell'opera finisca, compra il diritto al
    // vecchio prezzo e poi chiude lui l'asta (settle è aperta a tutti): la royalty è sua.
    // =====================================================================
    #[test]
    fun rt_hard_stale_reserved_listing_is_a_free_option_on_a_big_sale() {
        start_with_fee(100);
        let t = mint(b"a", ALICE, 1000);
        studio::list_right_to(&sig(ALICE), utf8(b"a"), MIN_RIGHT, MALLORY);  // accordo di settimane fa
        auction::create(&sig(ALICE), t, 100 * APT, APT, START, END, 0, 0, 500);
        let a = auction::last_auction();
        at(START);
        fund(BOB, 1000 * APT);
        auction::bid(&sig(BOB), a, 1000 * APT);
        at(END);
        // Mallory, prima che qualcuno chiuda: compra e chiude nella stessa sequenza
        fund(MALLORY, MIN_RIGHT);
        studio::buy_right(&sig(MALLORY), utf8(b"a"), MIN_RIGHT);
        auction::settle(a);
        studio::withdraw_royalties(&sig(MALLORY), utf8(b"a"), apt());
        assert!(bal(MALLORY) == 100 * APT, 0);   // 100 APT per 0,1 APT
    }

    // =====================================================================
    // H7 (BASSA/informativa). list_right_to accetta indirizzi che non firmeranno mai: il cassetto
    // di UN'ALTRA opera, un deposito del mercato, il token stesso. La vendita resta appesa (il
    // titolare la può togliere: niente blocco). can_burn dice true per il deposito del mercato
    // quando la royalty del creatore è 0, ma il mercato non ha strade per eliminare: ha retto.
    // =====================================================================
    #[test]
    fun rt_hard_reserved_to_unsignable_addresses_is_accepted() {
        start_with_fee(100);
        let t = mint(b"a", ALICE, 0);
        mint(b"b", ALICE, 0);
        studio::list_right_to(&sig(ALICE), utf8(b"a"), MIN_RIGHT, drawer(b"b"));
        studio::list_right_to(&sig(ALICE), utf8(b"a"), MIN_RIGHT, object::object_address(&t));
        exchange::list(&sig(ALICE), t, 1000, 0, 500);
        let l = exchange::last_listing();
        studio::list_right_to(&sig(ALICE), utf8(b"a"), MIN_RIGHT, l);
        assert!(studio::right_reserved_for(utf8(b"a")) == option::some(l), 0);
        assert!(studio::can_burn(object::object_address(&t), l), 1);   // vero, ma nessuno firma per l
        assert!(!studio::can_burn(object::object_address(&t), ALICE), 2);
        studio::unlist_right(&sig(ALICE), utf8(b"a"));
        exchange::cancel(&sig(ALICE), l);
        assert!(owner_of(t) == ALICE, 3);
    }

    // Ha retto: chi riceve il diritto mentre l'opera è in deposito non può eliminarla, e la venditrice
    // nemmeno (proprietario diretto = deposito).
    #[test]
    #[expected_failure(abort_code = 9, location = maison::studio)]
    fun rt_hard_held_escrowed_artwork_cannot_be_burned_by_seller_holder() {
        start_with_fee(100);
        let t = mint(b"a", ALICE, 1000);
        exchange::list(&sig(ALICE), t, 1000, 0, 500);
        studio::burn(&sig(ALICE), object::object_address(&t));
    }
}
