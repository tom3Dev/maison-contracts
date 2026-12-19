// AUDIT ESTERNO del mercato, versione "solo opere Maison.apt" (ramo market2, 11 dic 2026).
// Test d'attacco scritti da un revisore che non ha scritto il codice. Non toccano i sorgenti
// né i test esistenti. Le opere sono VERE (studio::mint con la firma del sito), come in fixtures.
//
// Gruppi:
//   M/L/I = difetti CONFERMATI: il test passa e l'ultima riga afferma lo stato dannoso
//           (chi ha l'opera, chi ha gli APT). Dove serve, un test gemello con expected_failure
//           mostra che la vittima non ha una via d'uscita.
//   A     = ipotesi su cui poggia il deposito, rese esplicite (il test FABBRICA un firmatario
//           che in catena non esiste, per mostrare che cosa succederebbe).
//   S     = attacchi provati e FALLITI, o uscite che non si bloccano: cose trovate solide.
#[test_only]
module maison_market::audit_tests {

    // Disegno di prova (mint.TEST_CANVAS = 0x01 + zlib(SVG)) e il suo sha3-256.
    const CANVAS: vector<u8> = x"0178da1d8b4b0ac0200c05af12720093fe36455df42a22add01f2ac6debeb5f0606098a75359a11efb990c6e39df3391882819d41557ea9999be02a1042fcb550d3230746d68b50bd1ed1edca72704f7fc88064724abdbcfbe93981bde";
    const CANVAS_HASH: vector<u8> = x"8eb0314ecf609db2ffbc79b2a046c287d00c12b68abda825555f71802e1ad1f1";
    use std::features;
    use std::option;
    use std::signer;
    use std::string::utf8;
    use aptos_std::ed25519;
    use aptos_framework::account;
    use aptos_framework::aptos_account;
    use aptos_framework::dispatchable_fungible_asset;
    use aptos_framework::event;
    use aptos_framework::fungible_asset;
    use aptos_framework::object::{Self, Object};
    use aptos_framework::primary_fungible_store;
    use aptos_token_objects::token::{Self, Token};
    use maison::studio;
    use maison_market::auction;
    use maison_market::exchange;
    use maison_market::fixtures::{start, start_with_fee, sig, fund, bal, at, mint, drawer, apt, owner_of};
    use maison_market::house;
    use maison_market::live;

    const U64_MAX: u64 = 18446744073709551615;
    const ALICE: address = @0xA11CE;      // venditrice
    const BOB: address = @0xB0B;
    const CAROL: address = @0xCA201;
    const DAVE: address = @0xDA7E;        // un passante
    const MALLORY: address = @0xBADB1D;   // complice di chi controlla la pausa
    const FEE: address = @0xFEE;

    const START: u64 = 2000;
    const END: u64 = 2000 + 3600;
    const CHAIN: u8 = 4;                  // come fixtures.move
    const NEVER: u64 = 18446744073709551615;

    // ---------- attrezzi ----------

    // Conia un'opera MODIFICABILE (fixtures::mint conia solo opere non modificabili).
    // Titolo "Bella", royalty 2,5% della Maison + `creator_bps`.
    fun mint_editable(id: vector<u8>, to: address, creator_bps: u64): Object<Token> {
        let (sk, pk) = ed25519::generate_keys();
        studio::set_signer_key(&sig(@maison), ed25519::validated_public_key_to_bytes(&pk));
        let msg = studio::mint_message(CANVAS_HASH, CHAIN, to, utf8(id), utf8(b""), utf8(b"Bella"), utf8(b"Desc"),
            utf8(b"https://maisonapt.app/bella"), true, creator_bps, 0, NEVER);
        let signature = ed25519::signature_to_bytes(&ed25519::sign_arbitrary_bytes(&sk, msg));
        studio::mint(&sig(to), CANVAS, utf8(id), utf8(b""), utf8(b"Bella"), utf8(b"Desc"),
            utf8(b"https://maisonapt.app/bella"), true, creator_bps, 0, NEVER, signature);
        object::address_to_object<Token>(*option::borrow(&studio::token_of(utf8(id))))
    }

    // `owner` modifica la sua opera con una firma del sito valida, come in produzione.
    fun edit(owner: address, t: Object<Token>, name: vector<u8>, uri: vector<u8>) {
        let addr = object::object_address(&t);
        let (_, _, edits) = studio::artwork_info(addr);
        let (sk, pk) = ed25519::generate_keys();
        studio::set_signer_key(&sig(@maison), ed25519::validated_public_key_to_bytes(&pk));
        let msg = studio::edit_message(CANVAS_HASH, CHAIN, owner, addr, edits, utf8(name), utf8(b"Desc"), utf8(uri), 0, NEVER);
        let signature = ed25519::signature_to_bytes(&ed25519::sign_arbitrary_bytes(&sk, msg));
        studio::edit(&sig(owner), CANVAS, addr, utf8(name), utf8(b"Desc"), utf8(uri), 0, NEVER, signature);
    }

    // Prova a prelevare `amount` APT dal deposito di `vault` come se fosse proprio.
    fun drain(thief: &signer, vault: address, amount: u64) {
        let store = primary_fungible_store::primary_store(vault, apt());
        dispatchable_fungible_asset::transfer(
            thief, store, primary_fungible_store::ensure_primary_store_exists(signer::address_of(thief), apt()), amount);
    }

    fun end_of(a: address): u64 {
        let (_, _, _, _, _, end, _) = auction::auction_info(a);
        end
    }

    fun addr_of(t: Object<Token>): address { object::object_address(&t) }

    // Alice mette all'asta un'opera con royalty 5% (2,5% Maison + 2,5% creatrice, al cassetto);
    // commissione della Casa 2,5% a 0xFEE. Riserva 1.000, rilancio 100, da 2000 a 5600.
    fun opened(): (Object<Token>, address) { opened_bps(250) }

    // Royalty del creatore a scelta: con 0 chi tiene l'opera la può eliminare anche senza il diritto
    // (studio v6: con royalty > 0 serve essere anche titolare del diritto, codice 34).
    fun opened_bps(creator_bps: u64): (Object<Token>, address) {
        start_with_fee(250);
        let t = mint(b"a", ALICE, creator_bps);
        auction::create(&sig(ALICE), t, 1000, 100, START, END, 300, 3600, 500);
        (t, auction::last_auction())
    }

    // Come sopra, con una puntata di Bob a 1.000 già dentro.
    fun opened_with_bid(): (Object<Token>, address) { opened_with_bid_bps(250) }

    fun opened_with_bid_bps(creator_bps: u64): (Object<Token>, address) {
        let (t, a) = opened_bps(creator_bps);
        fund(BOB, 1000);
        at(START);
        auction::bid(&sig(BOB), a, 1000);
        (t, a)
    }

    // =====================================================================
    // M1 (MEDIO). La pausa ferma le puntate ma non l'orologio dell'asta.
    //   Chi controlla la pausa decide chi vince: un complice punta, l'admin mette in pausa fino
    //   alla fine, nessuno può rilanciare, la venditrice non può annullare (c'è una puntata), e
    //   alla fine chiunque chiude. L'opera esce dal deposito al prezzo della puntata rimasta.
    //   house.move:12-14 dice che l'amministratore "NON ha nessuna strada verso token o APT in
    //   deposito": questa è una strada. (Il README, "Limiti noti", lo cita come limite.)
    // =====================================================================

    #[test]
    fun m1_pause_hands_the_auction_to_an_accomplice_at_reserve() {
        let (t, a) = opened();
        fund(MALLORY, 1000);
        fund(CAROL, 100000);                             // Carol avrebbe puntato molto di più
        at(START);
        auction::bid(&sig(MALLORY), a, 1000);            // il complice punta la riserva
        house::set_paused(&sig(@maison_market), true);   // l'admin ferma tutti gli altri
        at(END);
        auction::settle(a);                              // chiunque: funziona anche in pausa
        assert!(owner_of(t) == MALLORY, 0);
        assert!(bal(ALICE) == 925 && bal(drawer(b"a")) == 50 && bal(FEE) == 25, 1);
        assert!(bal(CAROL) == 100000 && bal(MALLORY) == 0, 2);
    }

    // Non serve nemmeno un complice: può puntare l'amministratore stesso (o chi gli ha rubato
    // la chiave), con lo stesso wallet con cui poi mette in pausa.
    #[test]
    fun m1_the_admin_itself_can_be_the_one_who_wins() {
        let (t, a) = opened();
        fund(@maison_market, 1000);
        fund(CAROL, 100000);
        at(START);
        auction::bid(&sig(@maison_market), a, 1000);
        house::set_paused(&sig(@maison_market), true);
        at(END);
        auction::settle(a);
        assert!(owner_of(t) == @maison_market && bal(ALICE) == 925 && bal(CAROL) == 100000, 0);
    }

    // Gemello 1: durante la pausa il rilancio onesto è rifiutato.
    #[test]   // dopo la correzione M1 (11 dic): la pausa non ferma le aste gia aperte
    fun m1_honest_rival_can_still_bid_while_paused() {
        let (_, a) = opened();
        fund(MALLORY, 1000);
        fund(CAROL, 100000);
        at(START);
        auction::bid(&sig(MALLORY), a, 1000);
        house::set_paused(&sig(@maison_market), true);
        auction::bid(&sig(CAROL), a, 50000);
        assert!(bal(MALLORY) == 1000, 0);                // superato e rimborsato
    }

    // Gemello 2: la venditrice non può sottrarsi (c'è una puntata).
    #[test]
    #[expected_failure(abort_code = 11, location = maison_market::auction)]
    fun m1_seller_cannot_escape_a_paused_auction_with_a_bid() {
        let (_, a) = opened();
        fund(MALLORY, 1000);
        at(START);
        auction::bid(&sig(MALLORY), a, 1000);
        house::set_paused(&sig(@maison_market), true);
        auction::cancel(&sig(ALICE), a);
    }

    // La pausa rende inutile anche il prolungamento appena aggiunto all'asta a tempo: il
    // complice punta all'ultimo secondo, la fine slitta di 5 minuti proprio perché gli altri
    // possano rispondere, ma in quei 5 minuti il mercato è in pausa.
    #[test]
    fun m1_pause_defeats_the_anti_sniping_extension_of_the_timed_auction() {
        let (t, a) = opened();
        fund(MALLORY, 5100);
        fund(CAROL, 100000);
        at(START);
        auction::bid(&sig(CAROL), a, 5000);
        at(END - 1);
        auction::bid(&sig(MALLORY), a, 5100);
        assert!(end_of(a) == END + 300, 0);              // la fine è slittata...
        house::set_paused(&sig(@maison_market), true);   // ...ma nessuno può più rispondere
        at(END + 300);
        auction::settle(a);
        assert!(owner_of(t) == MALLORY && bal(CAROL) == 100000, 1);
        // 5.100: royalty 255, commissione 127 (127,5 per difetto), venditrice 4.718
        assert!(bal(ALICE) == 4718 && bal(drawer(b"a")) == 255 && bal(FEE) == 127, 2);
    }

    // Stessa cosa nell'asta in diretta, dove tutto si gioca in pochi secondi: una pausa toglie
    // anche il "compra subito" a 50.000.
    #[test]
    fun m1_pause_in_a_live_auction_freezes_the_lowest_bid_as_winner() {
        start_with_fee(250);
        fund(MALLORY, 1000);
        fund(CAROL, 100000);
        let t = mint(b"a", ALICE, 250);
        live::create(&sig(ALICE), t, 1000, 100, 0, 60, 10, 25, 50000, 500);
        let a = auction::last_auction();
        auction::bid(&sig(MALLORY), a, 1000);
        house::set_paused(&sig(@maison_market), true);
        at(1060);
        auction::settle(a);
        assert!(owner_of(t) == MALLORY && bal(ALICE) == 925 && bal(CAROL) == 100000, 0);
    }

    // =====================================================================
    // L1 (BASSO). Un'offerta è legata all'indirizzo dell'opera, non a ciò che l'opera mostra.
    //   Le opere "modificabili" si possono cambiare (nome, descrizione, immagine) con
    //   studio::edit: basta essere il proprietario diretto e avere la firma del sito. Fra
    //   l'offerta e l'accettazione la proprietaria la cambia: chi ha offerto paga il prezzo
    //   pattuito per un'opera diversa. In vendita o all'asta non succede (vedi S6).
    // =====================================================================

    #[test]
    #[expected_failure(abort_code = 13, location = maison_market::exchange)]   // correzione L1 (11 dic)
    fun l1_offer_is_bound_to_the_content_of_an_editable_artwork() {
        start_with_fee(250);
        fund(BOB, 10000);
        let t = mint_editable(b"e", ALICE, 250);
        exchange::make_offer(&sig(BOB), t, 10000, 2000);                    // Bob offre per "Bella"
        assert!(token::name(t) == utf8(b"Bella"), 0);
        edit(ALICE, t, b"Brutta", b"https://maisonapt.app/brutta");          // Alice la cambia...
        exchange::accept_offer(&sig(ALICE), exchange::last_offer(), 0);     // ...e accetta
        assert!(owner_of(t) == BOB && bal(BOB) == 0 && bal(ALICE) == 9250, 1);
        assert!(token::name(t) == utf8(b"Brutta") && token::uri(t) == utf8(b"https://maisonapt.app/brutta"), 2);
    }

    // =====================================================================
    // L2 (BASSO). list / auction::create / live::create non hanno un tetto alla commissione:
    //   si annota quella che c'è nell'istante in cui la transazione entra. accept_offer ha
    //   min_proceeds; queste tre funzioni non hanno nulla di simile. La venditrice ha visto 1%
    //   e firma; un set_fee(500) che passa un attimo prima la lega al 5%.
    // =====================================================================

    #[test]
    fun l2_fee_raised_right_before_list_binds_the_seller() {
        start();                                         // 1%, incassato dall'amministratore
        fund(BOB, 10000);
        let t = mint(b"a", ALICE, 0);                    // royalty 2,5%
        assert!(house::fee_bps() == 100, 0);             // quel che Alice ha visto
        house::set_fee(&sig(@maison_market), 500);       // passa prima della sua transazione
        exchange::list(&sig(ALICE), t, 10000, 0, 500);
        exchange::buy(&sig(BOB), exchange::last_listing(), 10000);
        // Si aspettava 10.000 - 250 - 100 = 9.650; riceve 9.250.
        assert!(bal(ALICE) == 9250 && bal(@maison_market) == 500 && bal(drawer(b"a")) == 250, 1);
    }

    // Nell'asta è peggio: dopo la prima puntata la venditrice non può più annullare.
    #[test]
    fun l2_same_on_an_auction_and_after_the_first_bid_the_seller_is_locked_in() {
        start();
        fund(BOB, 10000);
        let t = mint(b"a", ALICE, 0);
        house::set_fee(&sig(@maison_market), 500);
        auction::create(&sig(ALICE), t, 10000, 100, 0, 1000 + 3600, 300, 3600, 500);
        let a = auction::last_auction();
        auction::bid(&sig(BOB), a, 10000);
        at(1000 + 3600);
        auction::settle(a);
        assert!(owner_of(t) == BOB && bal(ALICE) == 9250 && bal(@maison_market) == 500, 0);
    }

    // =====================================================================
    // L3 (BASSO, riguarda solo gli incassi della Casa). Un'inserzione senza scadenza tiene
    //   per sempre la commissione del giorno in cui è nata, anche dopo set_price. Chi mette
    //   l'opera in vendita a un prezzo impossibile quando la commissione è bassa, e fissa il
    //   prezzo vero solo quando vuole vendere, non paga mai gli aumenti successivi.
    // =====================================================================

    #[test]
    fun l3_set_price_takes_the_current_fee() {   // dopo la correzione L3 (11 dic)
        start_with_fee(100);
        fund(BOB, 10000);
        let t = mint(b"a", ALICE, 0);
        exchange::list(&sig(ALICE), t, U64_MAX, 0, 500);      // parcheggiata: prezzo impossibile
        let l = exchange::last_listing();
        house::set_fee(&sig(@maison_market), 500);       // la Casa passa al 5%
        at(1000 + 365 * 86400);                          // un anno dopo
        exchange::set_price(&sig(ALICE), l, 10000, 500);      // ora vende davvero: vale ancora l'1%
        exchange::buy(&sig(BOB), l, 10000);
        assert!(bal(FEE) == 500 && bal(ALICE) == 9250 && bal(drawer(b"a")) == 250, 0);
    }

    // =====================================================================
    // I (INFO). Cose da sapere, senza perdita di fondi.
    // =====================================================================

    // I1. house::quote usa la commissione di ADESSO, non quella annotata nell'inserzione: dopo
    //     un cambio di commissione la lettura dice una cosa e la vendita ne fa un'altra. Nessuna
    //     lettura né evento espone la commissione annotata (Listing.fee_bps, Auction.fee_bps).
    #[test]
    fun i1_quote_shows_the_current_fee_not_the_one_of_the_listing() {
        start_with_fee(100);
        fund(BOB, 10000);
        let t = mint(b"a", ALICE, 0);
        exchange::list(&sig(ALICE), t, 10000, 0, 500);
        house::set_fee(&sig(@maison_market), 500);
        let (payee, royalty, fee, rest) = house::quote(t, 10000);
        assert!(payee == drawer(b"a") && royalty == 250 && fee == 500 && rest == 9250, 0);   // la lettura
        exchange::buy(&sig(BOB), exchange::last_listing(), 10000);
        assert!(bal(ALICE) == 9650 && bal(FEE) == 100, 1);                                   // la vendita
    }

    // I2. offer_admin non emette nessun evento e il mercato non ha una lettura di pending_admin
    //     (lo studio v2 ha tutte e due: evento AdminOffered e studio::pending_admin).
    #[test]
    fun i2_offer_admin_leaves_no_trace_in_events() {
        start();
        house::offer_admin(&sig(@maison_market), BOB);
        assert!(event::emitted_events<house::AdminChanged>().length() == 0, 0);
        assert!(event::emitted_events<house::FeeChanged>().length() == 0, 1);
        assert!(event::emitted_events<house::FeeAddressChanged>().length() == 0, 2);
        assert!(event::emitted_events<house::PausedChanged>().length() == 0, 3);
        assert!(house::admin() == @maison_market, 4);
        assert!(option::is_none(&studio::pending_admin()), 5);    // lo studio invece la espone
        // Eppure il passaggio era davvero in corso: Bob accetta e diventa amministratore.
        house::accept_admin(&sig(BOB));
        assert!(house::admin() == BOB && event::emitted_events<house::AdminChanged>().length() == 1, 6);
    }

    // I3. expected_price è un'uguaglianza esatta: anche un RIBASSO del prezzo un attimo prima fa
    //     fallire l'acquisto (il venditore può far fallire gli acquisti a piacere; costa solo gas).
    // Dopo la correzione I3 (11 dic): il prezzo atteso e' un tetto, un ribasso non fa fallire.
    #[test]
    fun i3_price_lowered_right_before_buy_still_buys() {
        start();
        fund(BOB, 10000);
        let t = mint(b"a", ALICE, 0);
        exchange::list(&sig(ALICE), t, 10000, 0, 500);
        exchange::set_price(&sig(ALICE), exchange::last_listing(), 9000, 500);
        exchange::buy(&sig(BOB), exchange::last_listing(), 10000);
        assert!(owner_of(t) == BOB && bal(BOB) == 1000, 0);
    }

    // I4. Una puntata pari (o superiore) al "compra subito" non chiude l'asta: spegne il
    //     "compra subito" per tutti, e chi ha offerto il prezzo pieno può ancora essere superato.
    #[test]
    fun i4_bid_at_the_buy_now_price_closes_the_auction() {   // dopo la correzione I4 (11 dic)
        start_with_fee(250);
        fund(BOB, 100000);
        let t = mint(b"a", ALICE, 250);
        live::create(&sig(ALICE), t, 1000, 100, 0, 60, 10, 25, 50000, 500);
        let a = auction::last_auction();
        auction::bid(&sig(BOB), a, 60000);               // oltre il "compra subito": paga 50.000
        assert!(!auction::is_auction(a) && owner_of(t) == BOB && bal(BOB) == 50000, 0);
    }

    // I5. Al tetto dei prolungamenti (1 ora) l'asta torna a fine fissa: l'ultima puntata, un
    //     secondo prima del tetto, non lascia tempo di rispondere. Per arrivare al tetto
    //     bastano 12 rilanci minimi negli ultimi secondi. Vale ora anche per l'asta a tempo.
    #[test]
    fun i5_at_the_one_hour_cap_the_last_second_bid_wins_the_timed_auction() {
        let (t, a) = opened();
        fund(BOB, 1000000);
        fund(CAROL, 1000000);
        let (_, max_end) = auction::extension_info(a);
        assert!(max_end == END + 3600, 0);
        let amount = 1000;
        let end = END;
        while (end < max_end) {                          // dodici rilanci minimi negli ultimi secondi
            at(end - 1);
            auction::bid(&sig(BOB), a, amount);
            end = end_of(a);
            amount += 100;
        };
        assert!(end == max_end && amount == 1000 + 12 * 100, 1);
        at(max_end - 1);
        auction::bid(&sig(CAROL), a, amount);            // all'ultimo secondo: la fine non si muove più
        assert!(end_of(a) == max_end, 2);
        at(max_end);
        auction::settle(a);
        assert!(owner_of(t) == CAROL && bal(BOB) == 1000000, 3);
    }

    // Gemello (asta in diretta): al tetto, chi è stato superato all'ultimo secondo non può rispondere.
    #[test]
    #[expected_failure(abort_code = 6, location = maison_market::auction)]
    fun i5_at_the_cap_the_outbid_bidder_cannot_answer() {
        start_with_fee(250);
        fund(BOB, 100000);
        fund(CAROL, 100000);
        let t = mint(b"a", ALICE, 250);
        live::create(&sig(ALICE), t, 1000, 100, 0, 60, 10, 25, 0, 500);
        let a = auction::last_auction();
        at(1059);
        auction::bid(&sig(BOB), a, 1000);                // 1060 -> 1070
        at(1069);
        auction::bid(&sig(BOB), a, 1100);                // -> 1080
        at(1079);
        auction::bid(&sig(BOB), a, 1200);                // -> 1085 (tetto)
        at(1084);
        auction::bid(&sig(CAROL), a, 1300);              // all'ultimo secondo: la fine non si muove
        assert!(end_of(a) == 1085, 0);
        at(1085);
        auction::bid(&sig(BOB), a, 1400);                // Bob non può rispondere: E_ENDED
    }

    // I6. Il mercato accetta un'opera "nascosta" in modo reversibile (object::burn del
    //     framework, TombStone: wallet e indexer non la mostrano). Il compratore la riceve
    //     ancora marcata così finché non chiama object::unburn. Il vecchio proprietario NON può
    //     riprendersela (vedi S5).
    #[test]
    #[expected_failure(abort_code = 9, location = maison_market::house)]   // correzione I6 (11 dic)
    fun i6_tombstoned_artwork_cannot_be_listed() {
        start();
        fund(BOB, 100);
        let t = mint(b"a", ALICE, 0);
        object::burn(&sig(ALICE), t);
        exchange::list(&sig(ALICE), t, 100, 0, 500);
        exchange::buy(&sig(BOB), exchange::last_listing(), 100);
        assert!(owner_of(t) == BOB && object::is_burnt(t) && studio::is_artwork(addr_of(t)), 0);
        object::unburn(&sig(BOB), t);
        assert!(!object::is_burnt(t) && owner_of(t) == BOB, 1);
    }

    // I7. Un'opera mandata per sbaglio all'indirizzo di un deposito è persa (come gli APT):
    //     chiusa l'inserzione resta intestata a un indirizzo che non esiste più. Con lo studio v2
    //     non si può nemmeno eliminare (studio::burn chiede il proprietario diretto).
    #[test]
    fun i7_artwork_sent_by_mistake_to_an_escrow_address_is_lost() {
        start();
        let t = mint(b"a", ALICE, 0);
        let u = mint(b"u", BOB, 0);
        exchange::list(&sig(ALICE), t, 100, 0, 500);
        let l = exchange::last_listing();
        object::transfer(&sig(BOB), u, l);
        exchange::cancel(&sig(ALICE), l);
        assert!(owner_of(t) == ALICE && owner_of(u) == l && !object::is_object(l), 0);
    }

    #[test]
    #[expected_failure(abort_code = 0x50004, location = aptos_framework::object)]
    fun i7_and_its_owner_cannot_take_it_back() {
        start();
        let t = mint(b"a", ALICE, 0);
        let u = mint(b"u", BOB, 0);
        exchange::list(&sig(ALICE), t, 100, 0, 500);
        let l = exchange::last_listing();
        object::transfer(&sig(BOB), u, l);
        exchange::cancel(&sig(ALICE), l);
        object::transfer(&sig(BOB), u, BOB);
    }

    // I8. Ogni asta con puntate e ogni offerta lasciano per sempre in catena l'oggetto-deposito
    //     degli APT (primary store, non cancellabile): l'oggetto dell'asta/offerta sparisce,
    //     quello degli APT no. Costo di storage mai rimborsato, stato che cresce.
    #[test]
    fun i8_apt_store_objects_outlive_every_auction_and_offer() {
        let (_, a) = opened();
        fund(BOB, 20000);
        at(START);
        auction::bid(&sig(BOB), a, 10000);
        at(END);
        auction::settle(a);
        assert!(!object::is_object(a), 0);
        assert!(primary_fungible_store::primary_store_exists(a, apt()), 1);
        assert!(object::is_object(primary_fungible_store::primary_store_address(a, apt())), 2);

        let t2 = mint(b"b", ALICE, 0);
        exchange::make_offer(&sig(BOB), t2, 500, END + 100);
        let o = exchange::last_offer();
        exchange::cancel_offer(&sig(BOB), o);
        assert!(!object::is_object(o) && primary_fungible_store::primary_store_exists(o, apt()), 3);
    }

    // =====================================================================
    // A. Ipotesi su cui poggia il deposito, rese esplicite.
    // =====================================================================

    // A1. Tutta la sicurezza degli APT in deposito poggia su "nessuno può firmare per 0x0".
    //     Qui il test FABBRICA quel firmatario (in catena non esiste) per mostrare che cosa
    //     succederebbe: basta quello per svuotare ogni asta e ogni offerta.
    #[test]
    fun a1_a_signer_for_0x0_would_drain_every_vault() {
        let (_, a) = opened_with_bid();
        drain(&sig(@0x0), a, 1000);
        assert!(bal(@0x0) == 1000 && bal(a) == 0, 0);
    }

    // ...ma l'opera no: il trasferimento è spento sull'oggetto-deposito...
    #[test]
    #[expected_failure(abort_code = 0x50003, location = aptos_framework::object)]
    fun a1_even_a_signer_for_0x0_cannot_move_the_escrowed_artwork() {
        let (t, _) = opened();
        object::transfer(&sig(@0x0), t, DAVE);
    }

    // ...e non può nemmeno eliminarla: lo studio chiede il proprietario DIRETTO (il deposito),
    // non chi sta sopra nella catena dei proprietari.
    #[test]
    #[expected_failure(abort_code = 9, location = maison::studio)]
    fun a1_even_a_signer_for_0x0_cannot_burn_the_escrowed_artwork() {
        let (t, _) = opened();
        studio::burn(&sig(@0x0), addr_of(t));
    }

    // A2. Tolto il codice per "l'opera sparita dal deposito", house::close non ha più un piano B:
    //     se un'opera in deposito sparisse (oggi non c'è nessuna strada: vedi S1-S3), la puntata
    //     più alta resterebbe nel deposito per sempre. Qui il test FABBRICA il firmatario del
    //     deposito (in catena lo ha solo questo pacchetto) per far sparire l'opera.
    #[test]
    fun a2_if_an_escrowed_artwork_ever_vanished_the_top_bid_would_stay_in_the_vault() {
        let (t, a) = opened_with_bid_bps(0);
        studio::burn(&sig(a), addr_of(t));               // firmatario fabbricato dal test
        at(END);
        assert!(!object::is_object(addr_of(t)) && auction::is_auction(a), 0);
        assert!(bal(a) == 1000 && bal(BOB) == 0, 1);
    }

    // Dopo la correzione A2 (11 dic): settle rimborsa per intero e chiude, non resta bloccato.
    #[test]
    fun a2_settle_refunds_the_top_bid_if_the_artwork_vanished() {
        let (t, a) = opened_with_bid_bps(0);
        studio::burn(&sig(a), addr_of(t));
        at(END);
        auction::settle(a);
        assert!(!auction::is_auction(a) && bal(BOB) == 1000, 0);
    }

    #[test]
    #[expected_failure(abort_code = 11, location = maison_market::auction)]
    fun a2_and_the_seller_could_not_cancel() {
        let (t, a) = opened_with_bid_bps(0);
        studio::burn(&sig(a), addr_of(t));
        auction::cancel(&sig(ALICE), a);
    }

    // =====================================================================
    // S. Attacchi provati e falliti / uscite che non si bloccano.
    // =====================================================================

    // S1. Un'opera in deposito è del deposito, e sopra il deposito non c'è nessuno.
    #[test]
    fun s1_escrowed_artwork_belongs_to_the_escrow_and_to_nobody_above() {
        let (t, a) = opened_with_bid();
        let escrow = object::address_to_object<object::ObjectCore>(a);
        assert!(owner_of(t) == a && object::owner(escrow) == @0x0, 0);
        assert!(object::root_owner(t) == @0x0, 1);
        assert!(!object::owns(t, ALICE) && !object::owns(t, BOB) && !object::owns(t, @maison_market), 2);
        assert!(!object::owns(t, @maison) && !object::owns(escrow, ALICE), 3);
        assert!(!object::ungated_transfer_allowed(escrow) && object::ungated_transfer_allowed(t), 4);
        assert!(studio::is_artwork(addr_of(t)), 5);
    }

    // S2. studio::burn su un'opera in deposito: rifiutato a tutti (venditrice e miglior
    //     offerente sono già nei test esistenti). Qui: amministratore del mercato,
    //     amministratore dello studio, indirizzo della commissione, e la prima creatrice dopo
    //     che l'opera è passata di mano.
    #[test]
    #[expected_failure(abort_code = 9, location = maison::studio)]
    fun s2_market_admin_cannot_burn_an_escrowed_artwork() {
        let (t, _) = opened_with_bid();
        studio::burn(&sig(@maison_market), addr_of(t));
    }

    #[test]
    #[expected_failure(abort_code = 9, location = maison::studio)]
    fun s2_studio_admin_cannot_burn_an_escrowed_artwork() {
        let (t, _) = opened_with_bid();
        studio::burn(&sig(@maison), addr_of(t));
    }

    #[test]
    #[expected_failure(abort_code = 9, location = maison::studio)]
    fun s2_fee_address_cannot_burn_an_escrowed_artwork() {
        let (t, _) = opened_with_bid();
        studio::burn(&sig(FEE), addr_of(t));
    }

    #[test]
    #[expected_failure(abort_code = 9, location = maison::studio)]
    fun s2_first_creator_cannot_burn_her_artwork_listed_by_the_new_owner() {
        start();
        let t = mint(b"a", ALICE, 250);                  // Alice è la prima creatrice
        object::transfer(&sig(ALICE), t, BOB);
        exchange::list(&sig(BOB), t, 10000, 0, 500);
        studio::burn(&sig(ALICE), addr_of(t));
    }

    // Nemmeno il "nascondi" del framework (object::burn) si può mettere su un'opera in deposito.
    #[test]
    #[expected_failure(abort_code = 0x50004, location = aptos_framework::object)]
    fun s2_seller_cannot_tombstone_an_escrowed_artwork() {
        let (t, _) = opened_with_bid();
        object::burn(&sig(ALICE), t);
    }

    // S3. Proprietà indiretta. Un'opera chiusa in un oggetto di Alice è "di Alice" solo
    //     indirettamente: finché non la tira fuori non può eliminarla, venderla, metterla
    //     all'asta né cederla a un'offerta. Studio e mercato guardano entrambi il proprietario
    //     DIRETTO: non c'è modo di passare dalla catena dei proprietari.
    fun boxed(): (Object<Token>, address) {
        start();
        let t = mint(b"a", ALICE, 250);
        let cref = object::create_object(ALICE);
        let box = object::address_from_constructor_ref(&cref);
        object::transfer(&sig(ALICE), t, box);
        assert!(owner_of(t) == box && object::owns(t, ALICE), 900);
        (t, box)
    }

    #[test]
    #[expected_failure(abort_code = 9, location = maison::studio)]
    fun s3_indirect_owner_cannot_burn() {
        let (t, _) = boxed();
        studio::burn(&sig(ALICE), addr_of(t));
    }

    #[test]
    #[expected_failure(abort_code = 6, location = maison_market::house)]
    fun s3_indirect_owner_cannot_list() {
        let (t, _) = boxed();
        exchange::list(&sig(ALICE), t, 100, 0, 500);
    }

    #[test]
    #[expected_failure(abort_code = 6, location = maison_market::house)]
    fun s3_indirect_owner_cannot_auction() {
        let (t, _) = boxed();
        auction::create(&sig(ALICE), t, 1000, 100, 0, 1000 + 3600, 300, 3600, 500);
    }

    #[test]
    #[expected_failure(abort_code = 11, location = maison_market::exchange)]
    fun s3_indirect_owner_cannot_accept_an_offer() {
        let (t, _) = boxed();
        fund(BOB, 100);
        exchange::make_offer(&sig(BOB), t, 100, 2000);
        exchange::accept_offer(&sig(ALICE), exchange::last_offer(), 0);
    }

    // ...e appena la tira fuori (il framework lo permette al proprietario indiretto) tutto funziona.
    #[test]
    fun s3_once_taken_out_of_the_box_it_can_be_listed_and_sold() {
        let (t, _) = boxed();
        fund(BOB, 100);
        object::transfer(&sig(ALICE), t, ALICE);
        exchange::list(&sig(ALICE), t, 100, 0, 500);
        exchange::buy(&sig(BOB), exchange::last_listing(), 100);
        assert!(owner_of(t) == BOB, 0);
    }

    // S4. Nessuno svuota i depositi di APT: né l'indirizzo della commissione, né
    //     l'amministratore dello studio, né la prima creatrice, né il vincitore sugli APT
    //     rimasti per sbaglio dopo la chiusura, né la proprietaria dell'opera sull'offerta.
    //     (Venditrice, amministratore del mercato e puntatore sono già nei test esistenti.)
    #[test]
    #[expected_failure(abort_code = 0x50008, location = aptos_framework::fungible_asset)]
    fun s4_fee_address_cannot_drain_the_bids() {
        let (_, a) = opened_with_bid();
        drain(&sig(FEE), a, 1000);
    }

    #[test]
    #[expected_failure(abort_code = 0x50008, location = aptos_framework::fungible_asset)]
    fun s4_studio_admin_cannot_drain_the_bids() {
        let (_, a) = opened_with_bid();
        drain(&sig(@maison), a, 1000);
    }

    // Stesso tentativo con l'altra funzione di prelievo del framework (fungible_asset::withdraw).
    #[test]
    #[expected_failure(abort_code = 0x50008, location = aptos_framework::fungible_asset)]
    fun s4_seller_cannot_withdraw_the_bids_with_plain_fungible_asset_withdraw() {
        let (_, a) = opened_with_bid();
        let fa = fungible_asset::withdraw(&sig(ALICE), primary_fungible_store::primary_store(a, apt()), 1000);
        primary_fungible_store::deposit(ALICE, fa);
    }

    #[test]
    #[expected_failure(abort_code = 0x50008, location = aptos_framework::fungible_asset)]
    fun s4_winner_cannot_pull_stray_apt_out_of_a_closed_auction() {
        let (_, a) = opened_with_bid();
        fund(DAVE, 5000);
        aptos_account::transfer(&sig(DAVE), a, 5000);    // mandati per sbaglio
        at(END);
        auction::settle(a);
        assert!(bal(a) == 5000 && !object::is_object(a), 0);
        drain(&sig(BOB), a, 5000);
    }

    #[test]
    #[expected_failure(abort_code = 0x50008, location = aptos_framework::fungible_asset)]
    fun s4_artwork_owner_cannot_drain_an_offer_on_her_artwork() {
        start();
        fund(BOB, 10000);
        let t = mint(b"a", ALICE, 0);
        exchange::make_offer(&sig(BOB), t, 10000, 2000);
        drain(&sig(ALICE), exchange::last_offer(), 10000);
    }

    // S5. Il "nascondi" del framework (TombStone) non è una porta di servizio: chi ha nascosto
    //     l'opera prima di venderla non può riprendersela con object::unburn, né dal deposito
    //     né dal compratore.
    #[test]
    #[expected_failure(abort_code = 9, location = maison_market::house)]   // I6: un'opera nascosta non entra
    fun s5_seller_cannot_unburn_an_artwork_out_of_escrow() {
        start();
        let t = mint(b"a", ALICE, 0);
        object::burn(&sig(ALICE), t);
        exchange::list(&sig(ALICE), t, 100, 0, 500);
        object::unburn(&sig(ALICE), t);
    }

    #[test]
    #[expected_failure(abort_code = 9, location = maison_market::house)]   // I6: un'opera nascosta non entra
    fun s5_seller_cannot_unburn_a_sold_artwork_back() {
        start();
        fund(BOB, 100);
        let t = mint(b"a", ALICE, 0);
        object::burn(&sig(ALICE), t);
        exchange::list(&sig(ALICE), t, 100, 0, 500);
        exchange::buy(&sig(BOB), exchange::last_listing(), 100);
        object::unburn(&sig(ALICE), t);
    }

    // S6. Un'opera modificabile NON si può modificare mentre è in vendita o all'asta: il
    //     proprietario diretto è il deposito. Chi compra o punta riceve quel che ha visto.
    #[test]
    #[expected_failure(abort_code = 9, location = maison::studio)]
    fun s6_editable_artwork_cannot_be_edited_while_listed() {
        start();
        let t = mint_editable(b"e", ALICE, 250);
        exchange::list(&sig(ALICE), t, 10000, 0, 500);
        edit(ALICE, t, b"Brutta", b"https://maisonapt.app/brutta");
    }

    #[test]
    #[expected_failure(abort_code = 9, location = maison::studio)]
    fun s6_editable_artwork_cannot_be_edited_while_auctioned() {
        start();
        let t = mint_editable(b"e", ALICE, 250);
        auction::create(&sig(ALICE), t, 1000, 100, 0, 1000 + 3600, 300, 3600, 500);
        edit(ALICE, t, b"Brutta", b"https://maisonapt.app/brutta");
    }

    // S7. L'admin punta l'indirizzo della commissione sull'asta stessa, sul token in vendita o
    //     sul cassetto delle royalty: nessuna uscita si blocca, i conti tornano.
    #[test]
    fun s7_fee_address_pointed_at_the_escrow_the_token_or_the_drawer_never_blocks_exits() {
        start_with_fee(500);
        fund(BOB, 30000);
        let t1 = mint(b"a", ALICE, 250);
        let t2 = mint(b"b", ALICE, 250);
        let t3 = mint(b"c", ALICE, 250);
        auction::create(&sig(ALICE), t1, 1000, 100, START, END, 300, 3600, 500);
        let a1 = auction::last_auction();
        auction::create(&sig(ALICE), t2, 1000, 100, START, END, 300, 3600, 500);
        let a2 = auction::last_auction();
        auction::create(&sig(ALICE), t3, 1000, 100, START, END, 300, 3600, 500);
        let a3 = auction::last_auction();
        at(START);
        auction::bid(&sig(BOB), a1, 10000);
        auction::bid(&sig(BOB), a2, 10000);
        auction::bid(&sig(BOB), a3, 10000);
        at(END);
        house::set_fee_address(&sig(@maison_market), a1);
        auction::settle(a1);
        assert!(owner_of(t1) == BOB && bal(a1) == 500 && bal(ALICE) == 9000 && bal(drawer(b"a")) == 500, 0);
        house::set_fee_address(&sig(@maison_market), addr_of(t2));
        auction::settle(a2);
        assert!(owner_of(t2) == BOB && bal(addr_of(t2)) == 500 && bal(ALICE) == 18000, 1);
        house::set_fee_address(&sig(@maison_market), drawer(b"c"));
        auction::settle(a3);
        assert!(owner_of(t3) == BOB && bal(drawer(b"c")) == 1000 && bal(ALICE) == 27000, 2);
    }

    // S8. Funzioni di un modulo chiamate sull'oggetto di un altro: sempre rifiutate.
    #[test]
    #[expected_failure(abort_code = 2, location = maison_market::exchange)]
    fun s8_listing_cancel_cannot_close_an_auction() {
        let (_, a) = opened();
        exchange::cancel(&sig(ALICE), a);
    }

    #[test]
    #[expected_failure(abort_code = 2, location = maison_market::exchange)]
    fun s8_fixed_price_buy_cannot_take_an_auctioned_artwork() {
        let (_, a) = opened();
        fund(BOB, 1000);
        exchange::buy(&sig(BOB), a, 1000);
    }

    #[test]
    #[expected_failure(abort_code = 2, location = maison_market::exchange)]
    fun s8_set_price_cannot_touch_an_auction() {
        let (_, a) = opened();
        exchange::set_price(&sig(ALICE), a, 1, 500);
    }

    #[test]
    #[expected_failure(abort_code = 4, location = maison_market::auction)]
    fun s8_auction_settle_cannot_close_a_listing() {
        start();
        exchange::list(&sig(ALICE), mint(b"a", ALICE, 0), 100, 0, 500);
        at(999999);
        auction::settle(exchange::last_listing());
    }

    #[test]
    #[expected_failure(abort_code = 4, location = maison_market::auction)]
    fun s8_auction_cancel_cannot_close_a_listing() {
        start();
        exchange::list(&sig(ALICE), mint(b"a", ALICE, 0), 100, 0, 500);
        auction::cancel(&sig(ALICE), exchange::last_listing());
    }

    #[test]
    #[expected_failure(abort_code = 4, location = maison_market::auction)]
    fun s8_buy_now_cannot_take_a_listed_artwork() {
        start();
        fund(BOB, 100);
        exchange::list(&sig(ALICE), mint(b"a", ALICE, 0), 100, 0, 500);
        live::buy_now(&sig(BOB), exchange::last_listing(), 100);
    }

    #[test]
    #[expected_failure(abort_code = 4, location = maison_market::auction)]
    fun s8_bid_cannot_be_placed_on_an_offer() {
        start();
        fund(BOB, 100);
        fund(CAROL, 100);
        exchange::make_offer(&sig(BOB), mint(b"a", ALICE, 0), 100, 2000);
        auction::bid(&sig(CAROL), exchange::last_offer(), 100);
    }

    #[test]
    #[expected_failure(abort_code = 9, location = maison_market::exchange)]
    fun s8_cancel_offer_cannot_touch_a_listing() {
        start();
        exchange::list(&sig(ALICE), mint(b"a", ALICE, 0), 100, 0, 500);
        exchange::cancel_offer(&sig(ALICE), exchange::last_listing());
    }

    #[test]
    #[expected_failure(abort_code = 9, location = maison_market::exchange)]
    fun s8_accept_offer_cannot_touch_an_auction_vault() {
        let (_, a) = opened_with_bid();
        exchange::accept_offer(&sig(ALICE), a, 0);
    }

    #[test]
    #[expected_failure(abort_code = 2, location = maison_market::exchange)]
    fun s8_listing_cancel_cannot_touch_an_offer() {
        start();
        fund(BOB, 100);
        exchange::make_offer(&sig(BOB), mint(b"a", ALICE, 0), 100, 2000);
        exchange::cancel(&sig(BOB), exchange::last_offer());
    }

    // S9. Tempi ai limiti. Asta in diretta: inizio fra 7 giorni esatti, 24 ore, N = 300, tetto
    //     3600. Dodici puntate all'ultimo secondo portano la fine esattamente al tetto.
    #[test]
    fun s9_live_auction_at_the_limits_extends_exactly_to_the_cap_and_ends() {
        start_with_fee(250);
        fund(BOB, 1000000);
        fund(CAROL, 1000000);
        let t = mint(b"a", ALICE, 250);
        let s = 1000 + 7 * 86400;
        live::create(&sig(ALICE), t, 1000, 100, s, 86400, 300, 3600, 0, 500);
        let a = auction::last_auction();
        let (ext, max_end) = auction::extension_info(a);
        assert!(ext == 300 && max_end == s + 86400 + 3600, 0);
        let end = s + 86400;
        let amount = 1000;
        let i = 0;
        while (end < max_end) {
            at(end - 1);
            auction::bid(&sig(if (i % 2 == 0) BOB else CAROL), a, amount);
            let expected = if (end + 300 > max_end) max_end else end + 300;
            assert!(end_of(a) == expected, 1);
            end = expected;
            amount += 100;
            i += 1;
        };
        assert!(end == max_end && i == 12, 2);
        at(max_end);
        auction::settle(a);
        // l'ultima puntata (la dodicesima, i = 11) è di Carol: 1000 + 11 * 100 = 2100
        assert!(owner_of(t) == CAROL && bal(BOB) == 1000000 && bal(CAROL) == 1000000 - 2100, 3);
    }

    // Asta a tempo ai limiti: inizio fra 30 giorni esatti, durata 30 giorni esatti; una puntata
    // all'ultimo secondo sposta la fine di 5 minuti e non oltre.
    #[test]
    fun s9_timed_auction_at_the_limits_is_accepted_extends_and_settles() {
        start();
        fund(BOB, 1000);
        let t = mint(b"a", ALICE, 0);
        let s = 1000 + 30 * 86400;
        let e = s + 30 * 86400;
        auction::create(&sig(ALICE), t, 1000, 1, s, e, 300, 3600, 500);
        let a = auction::last_auction();
        let (ext, max_end) = auction::extension_info(a);
        assert!(ext == 300 && max_end == e + 3600, 0);
        at(e - 1);
        auction::bid(&sig(BOB), a, 1000);
        assert!(end_of(a) == e + 300, 1);
        at(e + 300);
        auction::settle(a);
        // 1.000: royalty 25 (2,5%), commissione 10 (1%), venditrice 965
        assert!(owner_of(t) == BOB && bal(ALICE) == 965 && bal(drawer(b"a")) == 25 && bal(@maison_market) == 10, 2);
    }

    // S10. Pagamenti a sé stessi: chi compra è anche l'indirizzo della commissione; poi lo è
    //      chi vende. Nessun blocco, conti giusti.
    #[test]
    fun s10_payments_to_oneself_do_not_abort() {
        start_with_fee(250);
        house::set_fee_address(&sig(@maison_market), BOB);
        fund(BOB, 10000);
        let t = mint(b"a", ALICE, 250);
        exchange::list(&sig(ALICE), t, 10000, 0, 500);
        exchange::buy(&sig(BOB), exchange::last_listing(), 10000);
        assert!(owner_of(t) == BOB && bal(BOB) == 250 && bal(ALICE) == 9250 && bal(drawer(b"a")) == 500, 0);
        house::set_fee_address(&sig(@maison_market), ALICE);
        fund(CAROL, 10000);
        exchange::list(&sig(BOB), t, 10000, 0, 500);
        exchange::buy(&sig(CAROL), exchange::last_listing(), 10000);
        assert!(owner_of(t) == CAROL && bal(BOB) == 250 + 9250 && bal(ALICE) == 9250 + 250 && bal(drawer(b"a")) == 1000, 1);
    }

    // S11. I conti di house::pay (non solo di house::split) tornano all'octa su vendite vere:
    //      28 combinazioni di prezzo e royalty (da 2,5% a 12,5%) con commissione al massimo.
    #[test]
    fun s11_real_sales_always_conserve_the_price() {
        start_with_fee(500);
        let prices = vector[1, 2, 39, 41, 9999, 10001, 123456789];
        let creator = vector[0, 1, 333, 1000];
        let i = 0;
        while (i < prices.length()) {
            let j = 0;
            while (j < creator.length()) {
                let p = prices[i];
                let id = vector[(65 + i as u8), (65 + j as u8)];
                let before = bal(ALICE) + bal(FEE);
                fund(BOB, p);
                let t = mint(id, ALICE, creator[j]);
                exchange::list(&sig(ALICE), t, p, 0, 500);
                exchange::buy(&sig(BOB), exchange::last_listing(), p);
                assert!(bal(ALICE) + bal(FEE) + bal(drawer(id)) == before + p, i * 10 + j);
                assert!(bal(BOB) == 0 && owner_of(t) == BOB, 1000 + i * 10 + j);
                j += 1;
            };
            i += 1;
        };
    }

    // S12. Chi è stato superato e la venditrice "nascondono" (object::burn) il proprio deposito
    //      APT per far fallire il rimborso e il pagamento: non funziona, gli APT arrivano.
    #[test]
    fun s12_burning_ones_own_apt_store_does_not_block_refunds_or_payouts() {
        let (t, a) = opened_with_bid();
        fund(CAROL, 10000);
        fund(ALICE, 1);                                  // così anche Alice ha un deposito da nascondere
        object::burn(&sig(BOB), primary_fungible_store::primary_store(BOB, apt()));
        object::burn(&sig(ALICE), primary_fungible_store::primary_store(ALICE, apt()));
        assert!(object::is_burnt(primary_fungible_store::primary_store(BOB, apt())), 0);
        auction::bid(&sig(CAROL), a, 10000);             // rimborso a Bob
        assert!(bal(BOB) == 1000, 1);
        at(END);
        auction::settle(a);                              // pagamento ad Alice
        assert!(owner_of(t) == CAROL && bal(ALICE) == 9251 && bal(drawer(b"a")) == 500 && bal(FEE) == 250, 2);
    }

    // S13. Le due pause sono indipendenti e nessuna delle due tocca le uscite dell'altro
    //      contratto: con lo studio in pausa il mercato lavora; col mercato in pausa il
    //      proprietario elimina la sua opera e le royalty si ritirano.
    #[test]
    fun s13_studio_pause_and_market_pause_do_not_block_each_other() {
        start_with_fee(250);
        fund(BOB, 20000);
        let t = mint(b"a", ALICE, 250);
        let u = mint(b"u", ALICE, 0);
        studio::set_paused(&sig(@maison), true);
        exchange::list(&sig(ALICE), t, 10000, 0, 500);
        exchange::buy(&sig(BOB), exchange::last_listing(), 10000);
        assert!(owner_of(t) == BOB && bal(drawer(b"a")) == 500, 0);
        house::set_paused(&sig(@maison_market), true);
        studio::withdraw_royalties(&sig(ALICE), utf8(b"a"), apt());   // studio v5: ritira solo il titolare
        assert!(bal(drawer(b"a")) == 0 && bal(@maison) == 250 && bal(ALICE) == 9250 + 250, 1);
        studio::burn(&sig(ALICE), addr_of(u));
        assert!(!studio::is_artwork(addr_of(u)), 2);
    }

    // =====================================================================
    // S14. Stessi giri con accese le opzioni che il framework LEGGE su questo percorso, nello
    //   stato in cui sono in mainnet (letto dalla catena l'11 dic 2026: 50, 57, 60, 67, 79, 90,
    //   91 accese; 68 spenta). Non è l'insieme completo delle opzioni di mainnet: le altre non
    //   sono lette dal codice Move usato qui. I 192 test esistenti girano con TUTTE le opzioni
    //   spente: aptos_account::transfer crea una risorsa Account per ogni destinatario nuovo. In
    //   mainnet ogni indirizzo è già un account: rami diversi del framework. Una variante
    //   accende anche la 68 (saldi "concorrenti"), se un giorno la governance la accendesse.
    // =====================================================================

    fun mainnet_flags(also_68: bool) {
        // 50 CONCURRENT_FUNGIBLE_ASSETS, 57 MODULE_EVENT_MIGRATION, 60 COIN_TO_FUNGIBLE_ASSET_MIGRATION,
        // 67 CONCURRENT_FUNGIBLE_BALANCE, 79 COLLECTION_OWNER, 90 NEW_ACCOUNTS_DEFAULT_TO_FA_STORE,
        // 91 DEFAULT_ACCOUNT_RESOURCE; 68 DEFAULT_TO_CONCURRENT_FUNGIBLE_BALANCE.
        let on = vector[50, 57, 60, 67, 79, 90, 91];
        if (also_68) on.push_back(68);
        features::change_feature_flags_for_testing(&sig(@0x1), on, vector[]);
        assert!(features::is_default_account_resource_enabled(), 9000);
        assert!(features::default_to_concurrent_fungible_balance_enabled() == also_68, 9001);
        assert!(account::exists_at(@0xDEAD), 9002);      // ogni indirizzo è già un account
    }

    // Asta a tempo: puntata, rilancio con rimborso, puntata all'ultimo secondo con
    // prolungamento, chiusura, royalty nel cassetto, ritiro dal cassetto.
    fun flow_timed_auction(also_68: bool) {
        mainnet_flags(also_68);
        start_with_fee(250);
        fund(BOB, 100000);
        fund(CAROL, 100000);
        let t = mint(b"a", ALICE, 250);
        auction::create(&sig(ALICE), t, 1000, 100, START, END, 300, 3600, 500);
        let a = auction::last_auction();
        at(START);
        auction::bid(&sig(BOB), a, 1000);
        assert!(fungible_asset::is_concurrent(primary_fungible_store::primary_store(a, apt())) == also_68, 0);
        auction::bid(&sig(CAROL), a, 9000);
        assert!(bal(BOB) == 100000 && bal(CAROL) == 91000 && bal(a) == 9000, 1);
        at(END - 1);
        auction::bid(&sig(BOB), a, 10000);
        assert!(end_of(a) == END + 300 && bal(CAROL) == 100000 && bal(a) == 10000, 2);
        at(END + 300);
        auction::settle(a);
        assert!(owner_of(t) == BOB && !object::is_object(a), 3);
        assert!(bal(drawer(b"a")) == 500 && bal(FEE) == 250 && bal(ALICE) == 9250 && bal(a) == 0, 4);
        studio::withdraw_royalties(&sig(ALICE), utf8(b"a"), apt());   // studio v5: ritira solo il titolare
        assert!(bal(drawer(b"a")) == 0 && bal(@maison) == 250 && bal(ALICE) == 9500, 5);
    }

    #[test]
    fun s14_mainnet_flags_timed_auction_bid_outbid_extend_settle() { flow_timed_auction(false) }

    #[test]
    fun s14_flag_68_too_timed_auction_bid_outbid_extend_settle() { flow_timed_auction(true) }

    #[test]
    fun s14_mainnet_flags_live_auction_and_buy_now_refund() {
        mainnet_flags(false);
        start_with_fee(250);
        fund(BOB, 100000);
        fund(CAROL, 100000);
        let t = mint(b"a", ALICE, 250);
        live::create(&sig(ALICE), t, 1000, 100, 0, 60, 10, 25, 50000, 500);
        let a = auction::last_auction();
        at(1059);
        auction::bid(&sig(BOB), a, 20000);
        assert!(end_of(a) == 1070, 0);
        live::buy_now(&sig(CAROL), a, 50000);
        assert!(owner_of(t) == CAROL && bal(BOB) == 100000 && bal(CAROL) == 50000 && bal(a) == 0, 1);
        assert!(bal(drawer(b"a")) == 2500 && bal(FEE) == 1250 && bal(ALICE) == 46250, 2);
    }

    fun flow_listing_and_offers(also_68: bool) {
        mainnet_flags(also_68);
        start_with_fee(250);
        fund(BOB, 100000);
        fund(CAROL, 100000);
        let t = mint(b"a", ALICE, 250);
        // inserzione comprata
        exchange::list(&sig(ALICE), t, 10000, 0, 500);
        exchange::buy(&sig(BOB), exchange::last_listing(), 10000);
        assert!(owner_of(t) == BOB && bal(drawer(b"a")) == 500 && bal(FEE) == 250 && bal(ALICE) == 9250, 0);
        // offerta accettata, offerta ritirata, offerta scaduta chiusa da un passante
        exchange::make_offer(&sig(CAROL), t, 20000, 2000);
        let o1 = exchange::last_offer();
        exchange::make_offer(&sig(CAROL), t, 5000, 2000);
        let o2 = exchange::last_offer();
        exchange::make_offer(&sig(CAROL), t, 7000, 1500);
        let o3 = exchange::last_offer();
        exchange::accept_offer(&sig(BOB), o1, 18500);
        assert!(owner_of(t) == CAROL && bal(BOB) == 90000 + 18500, 1);
        exchange::cancel_offer(&sig(CAROL), o2);
        at(1500);
        exchange::cancel_offer(&sig(DAVE), o3);
        assert!(bal(CAROL) == 80000 && bal(o1) == 0 && bal(o2) == 0 && bal(o3) == 0, 2);
        // inserzione annullata e inserzione scaduta chiusa da un passante
        exchange::list(&sig(CAROL), t, 10000, 0, 500);
        exchange::cancel(&sig(CAROL), exchange::last_listing());
        exchange::list(&sig(CAROL), t, 10000, 1600, 500);
        at(1600);
        exchange::cancel(&sig(DAVE), exchange::last_listing());
        assert!(owner_of(t) == CAROL, 3);
        // la proprietaria elimina l'opera; un'offerta rimasta aperta si ritira
        exchange::make_offer(&sig(BOB), t, 1000, 5000);
        // studio v6: per eliminarla Carol compra prima il diritto di royalty da Alice (codice 34 altrimenti)
        fund(CAROL, 10_000_000);
        studio::list_right(&sig(ALICE), utf8(b"a"), 10_000_000);
        studio::buy_right(&sig(CAROL), utf8(b"a"), 10_000_000);
        studio::burn(&sig(CAROL), addr_of(t));
        exchange::cancel_offer(&sig(BOB), exchange::last_offer());
        assert!(bal(BOB) == 108500 && !studio::is_artwork(addr_of(t)), 4);
    }

    #[test]
    fun s14_mainnet_flags_listing_offers_and_burn() { flow_listing_and_offers(false) }

    #[test]
    fun s14_flag_68_too_listing_offers_and_burn() { flow_listing_and_offers(true) }

    // Uscite in pausa con le opzioni di mainnet: inserzione, offerta, asta con e senza puntate.
    #[test]
    fun s14_mainnet_flags_every_exit_works_while_paused() {
        mainnet_flags(false);
        start_with_fee(250);
        fund(BOB, 20000);
        let t1 = mint(b"a", ALICE, 250);
        let t2 = mint(b"b", ALICE, 250);
        let t3 = mint(b"c", ALICE, 250);
        let t4 = mint(b"d", ALICE, 250);
        exchange::list(&sig(ALICE), t1, 10000, 0, 500);
        let l = exchange::last_listing();
        exchange::make_offer(&sig(BOB), t4, 5000, 9000);
        let o = exchange::last_offer();
        auction::create(&sig(ALICE), t2, 1000, 100, START, END, 300, 3600, 500);
        let a2 = auction::last_auction();
        auction::create(&sig(ALICE), t3, 1000, 100, START, END, 300, 3600, 500);
        let a3 = auction::last_auction();
        at(START);
        auction::bid(&sig(BOB), a2, 10000);
        house::set_paused(&sig(@maison_market), true);
        exchange::cancel(&sig(ALICE), l);
        exchange::cancel_offer(&sig(BOB), o);
        auction::cancel(&sig(ALICE), a3);
        at(END);
        auction::settle(a2);
        assert!(owner_of(t1) == ALICE && owner_of(t3) == ALICE && owner_of(t2) == BOB && owner_of(t4) == ALICE, 0);
        assert!(bal(BOB) == 10000 && bal(ALICE) == 9250 && bal(drawer(b"b")) == 500 && bal(FEE) == 250, 1);
    }

    // Con le opzioni di mainnet nessuno svuota comunque i depositi.
    #[test]
    #[expected_failure(abort_code = 0x50008, location = aptos_framework::fungible_asset)]
    fun s14_mainnet_flags_seller_still_cannot_drain_the_bids() {
        mainnet_flags(false);
        let (_, a) = opened_with_bid();
        drain(&sig(ALICE), a, 1000);
    }

    #[test]
    #[expected_failure(abort_code = 9, location = maison::studio)]
    fun s14_mainnet_flags_seller_still_cannot_burn_an_escrowed_artwork() {
        mainnet_flags(false);
        let (t, _) = opened_with_bid();
        studio::burn(&sig(ALICE), addr_of(t));
    }
}
