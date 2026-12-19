// Versione 2: rimborso, eliminazione di un conio, cassetto delle royalty, pausa.
// Ogni test o mostra che la cosa funziona, o dimostra un attacco fallito
// (expected_failure con codice e modulo precisi), o documenta un comportamento da conoscere.
#[test_only]
module maison::v2_tests {

    // Disegno di prova (mint.TEST_CANVAS = 0x01 + zlib(SVG)) e il suo sha3-256.
    const CANVAS: vector<u8> = x"0178da1d8b4b0ac0200c05af12720093fe36455df42a22add01f2ac6debeb5f0606098a75359a11efb990c6e39df3391882819d41557ea9999be02a1042fcb550d3230746d68b50bd1ed1edca72704f7fc88064724abdbcfbe93981bde";
    const CANVAS_HASH: vector<u8> = x"8eb0314ecf609db2ffbc79b2a046c287d00c12b68abda825555f71802e1ad1f1";
    use std::option;
    use std::signer;
    use std::string::{utf8, String};
    use std::vector;
    use aptos_std::ed25519;
    use aptos_framework::account;
    use aptos_framework::aptos_account;
    use aptos_framework::aptos_coin;
    use aptos_framework::aptos_coin::AptosCoin;
    use aptos_framework::chain_id;
    use aptos_framework::coin;
    use aptos_framework::event;
    use aptos_framework::fungible_asset::Metadata;
    use aptos_framework::object::{Self, Object};
    use aptos_framework::primary_fungible_store;
    use aptos_framework::timestamp;
    use aptos_token_objects::collection::{Self, Collection};
    use aptos_token_objects::royalty;
    use aptos_token_objects::token::{Self, Token};
    use maison::studio;

    const CHAIN: u8 = 4;
    const URI: vector<u8> = b"https://maisonapt.app/m";

    // ---------- preparazione ----------

    fun key_setup(fx: &signer, publisher: &signer): ed25519::SecretKey {
        timestamp::set_time_has_started_for_testing(fx);
        timestamp::update_global_time_for_test_secs(1000);
        chain_id::initialize_for_test(fx, CHAIN);
        account::create_account_for_test(signer::address_of(publisher));
        studio::init_for_test(publisher);
        let (sk, pk) = ed25519::generate_keys();
        studio::set_signer_key(publisher, ed25519::validated_public_key_to_bytes(&pk));
        sk
    }

    fun fund(addr: address, amount: u64) {
        if (!account::exists_at(addr)) { account::create_account_for_test(addr); };
        primary_fungible_store::deposit(addr, aptos_coin::mint_apt_fa_for_test(amount));
    }

    // Un marketplace paga la royalty al cassetto.
    fun pay(drawer: address, amount: u64) {
        primary_fungible_store::deposit(drawer, aptos_coin::mint_apt_fa_for_test(amount));
    }

    fun bal(addr: address): u64 { coin::balance<AptosCoin>(addr) }

    fun apt(): Object<Metadata> { object::address_to_object<Metadata>(@0xa) }

    fun sign(sk: &ed25519::SecretKey, msg: vector<u8>): vector<u8> {
        ed25519::signature_to_bytes(&ed25519::sign_arbitrary_bytes(sk, msg))
    }

    fun start_c(sk: &ed25519::SecretKey, user: &signer, id: vector<u8>, fee: u64) {
        let msg = studio::start_message(CHAIN, signer::address_of(user), utf8(id), fee, 2000);
        studio::start_work(user, utf8(id), fee, 2000, sign(sk, msg));
    }

    fun mint_sig(sk: &ed25519::SecretKey, who: address, id: vector<u8>, commission: vector<u8>,
                 editable: bool, royalty_bps: u64, fee: u64): vector<u8> {
        sign(sk, studio::mint_message(CANVAS_HASH, CHAIN, who, utf8(id), utf8(commission), utf8(b"Title"), utf8(b"Desc"),
            utf8(URI), editable, royalty_bps, fee, 2000))
    }

    fun do_mint(user: &signer, id: vector<u8>, commission: vector<u8>, editable: bool, royalty_bps: u64,
                fee: u64, sig: vector<u8>) {
        studio::mint(user, CANVAS, utf8(id), utf8(commission), utf8(b"Title"), utf8(b"Desc"), utf8(URI),
            editable, royalty_bps, fee, 2000, sig);
    }

    fun mint_c(sk: &ed25519::SecretKey, user: &signer, id: vector<u8>, commission: vector<u8>,
               editable: bool, royalty_bps: u64, fee: u64): address {
        let sig = mint_sig(sk, signer::address_of(user), id, commission, editable, royalty_bps, fee);
        do_mint(user, id, commission, editable, royalty_bps, fee, sig);
        *option::borrow(&studio::token_of(utf8(id)))
    }

    fun edit0(sk: &ed25519::SecretKey, user: &signer, tok: address) {
        let msg = studio::edit_message(CANVAS_HASH, CHAIN, signer::address_of(user), tok, 0, utf8(b"New"), utf8(b"New desc"),
            utf8(URI), 0, 2000);
        studio::edit(user, CANVAS, tok, utf8(b"New"), utf8(b"New desc"), utf8(URI), 0, 2000, sign(sk, msg));
    }

    fun obj(a: address): Object<Token> { object::address_to_object<Token>(a) }

    fun house(): address { object::create_object_address(&@maison, b"maison-house") }

    fun coll(): Object<Collection> {
        object::address_to_object<Collection>(
            collection::create_collection_address(&house(), &utf8(b"Maison.apt")))
    }

    fun handover(publisher: &signer, admin2: &signer) {
        let who = signer::address_of(admin2);
        if (!account::exists_at(who)) { account::create_account_for_test(who); };
        studio::offer_admin(publisher, who);
        studio::accept_admin(admin2);
    }

    fun repeat(b: vector<u8>, n: u64): vector<u8> {
        let out = vector::empty<u8>();
        while (n > 0) { vector::append(&mut out, b); n = n - 1; };
        out
    }

    fun s(b: vector<u8>): String { utf8(b) }

    // =====================================================================
    // A. Rimborso
    // =====================================================================

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    fun refund_returns_exact_fee_to_payer(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        fund(@0x123, 1000);
        start_c(&sk, user, b"w-1", 250);
        assert!(bal(@maison) == 250 && bal(@0x123) == 750, 0);
        assert!(studio::work_paid(s(b"w-1")) == option::some(@0x123), 1);
        assert!(!studio::work_refunded(s(b"w-1")), 2);
        let (payer, fee, state) = studio::commission_info(s(b"w-1"));
        assert!(payer == @0x123 && fee == 250 && state == 0, 3);

        studio::refund(publisher, s(b"w-1"));
        assert!(bal(@maison) == 0 && bal(@0x123) == 1000, 4);
        // per il sito: rimborsata = non pagata
        assert!(option::is_none(&studio::work_paid(s(b"w-1"))), 5);
        assert!(studio::work_refunded(s(b"w-1")), 6);
        let (payer, fee, state) = studio::commission_info(s(b"w-1"));
        assert!(payer == @0x123 && fee == 250 && state == 2, 7);
        assert!(event::was_event_emitted(&studio::refunded_event(s(b"w-1"), @0x123, 250, @maison)), 8);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 14, location = maison::studio)]
    fun double_refund_fails(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        fund(@0x123, 1000);
        fund(@maison, 5000);               // l'amministratore avrebbe anche i fondi per pagare due volte
        start_c(&sk, user, b"w-1", 250);
        studio::refund(publisher, s(b"w-1"));
        studio::refund(publisher, s(b"w-1"));
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, stranger = @0x456)]
    #[expected_failure(abort_code = 1, location = maison::studio)]
    fun refund_by_stranger_fails(fx: &signer, publisher: &signer, user: &signer, stranger: &signer) {
        let sk = key_setup(fx, publisher);
        fund(@0x123, 1000);
        start_c(&sk, user, b"w-1", 250);
        studio::refund(stranger, s(b"w-1"));
    }

    // Chi ha pagato non si rimborsa da solo: decide la Maison.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 1, location = maison::studio)]
    fun payer_cannot_refund_himself(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        fund(@0x123, 1000);
        start_c(&sk, user, b"w-1", 250);
        studio::refund(user, s(b"w-1"));
    }

    #[test(fx = @aptos_framework, publisher = @maison)]
    #[expected_failure(abort_code = 13, location = maison::studio)]
    fun refund_of_unknown_commission_fails(fx: &signer, publisher: &signer) {
        let _sk = key_setup(fx, publisher);
        fund(@maison, 5000);
        studio::refund(publisher, s(b"never-paid"));
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 14, location = maison::studio)]
    fun refund_then_mint_fails(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        fund(@0x123, 1000);
        start_c(&sk, user, b"w-1", 250);
        studio::refund(publisher, s(b"w-1"));
        mint_c(&sk, user, b"a1", b"w-1", false, 0, 300);
    }

    // Una firma di conio fatta PRIMA del rimborso (vale 5 minuti) non vale più dopo.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 14, location = maison::studio)]
    fun mint_signature_issued_before_refund_is_dead(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        fund(@0x123, 1000);
        start_c(&sk, user, b"w-1", 250);
        let sig = mint_sig(&sk, @0x123, b"a1", b"w-1", false, 0, 300);
        studio::refund(publisher, s(b"w-1"));
        do_mint(user, b"a1", b"w-1", false, 0, 300, sig);
    }

    // Rimborsata e poi "ripagata" con una firma nuova: no, lo stesso id non si paga due volte.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 5, location = maison::studio)]
    fun refund_then_start_again_fails(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        fund(@0x123, 1000);
        start_c(&sk, user, b"w-1", 250);
        studio::refund(publisher, s(b"w-1"));
        start_c(&sk, user, b"w-1", 250);
    }

    // Opera coniata: l'inizio lavoro non si rimborsa più.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 4, location = maison::studio)]
    fun mint_then_refund_fails(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        fund(@0x123, 1000);
        start_c(&sk, user, b"w-1", 250);
        mint_c(&sk, user, b"a1", b"w-1", false, 0, 300);
        let (_, _, state) = studio::commission_info(s(b"w-1"));
        assert!(state == 1, 0);
        studio::refund(publisher, s(b"w-1"));
    }

    // Nemmeno dopo l'eliminazione del token: la commissione resta "coniata".
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 4, location = maison::studio)]
    fun mint_burn_then_refund_fails(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        fund(@0x123, 1000);
        start_c(&sk, user, b"w-1", 250);
        let tok = mint_c(&sk, user, b"a1", b"w-1", false, 0, 300);
        studio::burn(user, tok);
        studio::refund(publisher, s(b"w-1"));
    }

    // Dopo il passaggio di consegne rimborsa (e paga) il nuovo amministratore.
    #[test(fx = @aptos_framework, publisher = @maison, admin2 = @0x789, user = @0x123)]
    fun refund_after_handover_is_paid_by_new_admin(fx: &signer, publisher: &signer, admin2: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        fund(@0x123, 1000);
        start_c(&sk, user, b"w-1", 250);   // incassato dal vecchio amministratore
        handover(publisher, admin2);
        fund(@0x789, 400);
        studio::refund(admin2, s(b"w-1"));
        assert!(bal(@0x789) == 150 && bal(@maison) == 250 && bal(@0x123) == 1000, 0);
        assert!(event::was_event_emitted(&studio::refunded_event(s(b"w-1"), @0x123, 250, @0x789)), 1);
    }

    #[test(fx = @aptos_framework, publisher = @maison, admin2 = @0x789, user = @0x123)]
    #[expected_failure(abort_code = 1, location = maison::studio)]
    fun old_admin_cannot_refund(fx: &signer, publisher: &signer, admin2: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        fund(@0x123, 1000);
        start_c(&sk, user, b"w-1", 250);
        handover(publisher, admin2);
        studio::refund(publisher, s(b"w-1"));
    }

    // L'amministratore non ha i fondi: il rimborso fallisce per intero (e la commissione resta pagata).
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure]
    fun refund_without_funds_fails(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        fund(@0x123, 1000);
        start_c(&sk, user, b"w-1", 250);
        aptos_account::transfer(publisher, @0x999, 250);   // l'incasso è già stato spostato altrove
        studio::refund(publisher, s(b"w-1"));
    }

    // Commissione a costo zero: il rimborso la chiude senza spostare denaro.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    fun refund_of_zero_fee_commission(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        start_c(&sk, user, b"w-0", 0);
        studio::refund(publisher, s(b"w-0"));
        assert!(studio::work_refunded(s(b"w-0")), 0);
    }

    // Due commissioni dello stesso wallet: il rimborso di una non tocca l'altra.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    fun refund_touches_only_its_commission(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        fund(@0x123, 1000);
        start_c(&sk, user, b"w-1", 250);
        start_c(&sk, user, b"w-2", 100);
        studio::refund(publisher, s(b"w-1"));
        assert!(bal(@maison) == 100 && bal(@0x123) == 900, 0);
        assert!(studio::work_paid(s(b"w-2")) == option::some(@0x123), 1);
        let tok = mint_c(&sk, user, b"a2", b"w-2", false, 0, 0);
        assert!(object::owner(obj(tok)) == @0x123, 2);
    }

    // =====================================================================
    // B. Conio legato alla commissione; identificativi
    // =====================================================================

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 13, location = maison::studio)]
    fun mint_with_unknown_commission_fails(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", b"never-paid", false, 0, 0);
    }

    // La commissione di un altro wallet non si usa, nemmeno con una firma del sito.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, thief = @0x456)]
    #[expected_failure(abort_code = 15, location = maison::studio)]
    fun mint_with_someone_elses_commission_fails(fx: &signer, publisher: &signer, user: &signer, thief: &signer) {
        let sk = key_setup(fx, publisher);
        fund(@0x123, 1000);
        start_c(&sk, user, b"w-1", 250);
        mint_c(&sk, thief, b"a1", b"w-1", false, 0, 0);
    }

    // La commissione sta nei byte firmati: non si può cambiare...
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 3, location = maison::studio)]
    fun mint_swapping_commission_fails(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        fund(@0x123, 1000);
        start_c(&sk, user, b"w-1", 250);
        start_c(&sk, user, b"w-2", 250);
        let sig = mint_sig(&sk, @0x123, b"a1", b"w-1", false, 0, 0);
        do_mint(user, b"a1", b"w-2", false, 0, 0, sig);
    }

    // ...né togliere (per sfuggire a un rimborso già fatto).
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 3, location = maison::studio)]
    fun mint_dropping_commission_fails(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        fund(@0x123, 1000);
        start_c(&sk, user, b"w-1", 250);
        let sig = mint_sig(&sk, @0x123, b"a1", b"w-1", false, 0, 0);
        studio::refund(publisher, s(b"w-1"));
        do_mint(user, b"a1", b"", false, 0, 0, sig);
    }

    #[test(fx = @aptos_framework, publisher = @maison, thief = @0x456)]
    #[expected_failure(abort_code = 3, location = maison::studio)]
    fun mint_signature_of_other_wallet_fails(fx: &signer, publisher: &signer, thief: &signer) {
        let sk = key_setup(fx, publisher);
        let sig = mint_sig(&sk, @0x123, b"a1", b"", false, 0, 0);
        do_mint(thief, b"a1", b"", false, 0, 0, sig);
    }

    // Opere Founder: nessuna commissione (vuota), si conia lo stesso; l'evento lo dice.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    fun mint_without_commission_ok(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_c(&sk, user, b"a1", b"", true, 300, 0);
        assert!(studio::artwork_id_of(tok) == s(b"a1") && studio::is_artwork(tok), 0);
        assert!(event::was_event_emitted(&studio::minted_event(tok, s(b"a1"), s(b""), @0x123, true, 300, 0)), 1);
    }

    // Un pagamento, un'opera: la stessa commissione non conia una seconda opera, nemmeno se il sito lo firma.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 19, location = maison::studio)]
    fun one_commission_cannot_mint_two_artworks(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        fund(@0x123, 1000);
        start_c(&sk, user, b"w-1", 250);
        mint_c(&sk, user, b"a1", b"w-1", false, 0, 0);
        mint_c(&sk, user, b"a2", b"w-1", false, 0, 0);
    }

    // Nemmeno dopo aver eliminato la prima opera: la commissione resta usata.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 19, location = maison::studio)]
    fun used_commission_cannot_mint_again_after_burn(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        fund(@0x123, 1000);
        start_c(&sk, user, b"w-1", 250);
        let tok = mint_c(&sk, user, b"a1", b"w-1", false, 0, 0);
        studio::burn(user, tok);
        mint_c(&sk, user, b"a2", b"w-1", false, 0, 0);
    }

    // Se il conio fallisce (qui: firma per un'altra cifra) la commissione NON viene consumata: si riprova.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    fun commission_is_used_only_by_a_successful_mint(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        fund(@0x123, 1000);
        start_c(&sk, user, b"w-1", 250);
        let (_, _, state) = studio::commission_info(s(b"w-1"));
        assert!(state == 0, 0);
        mint_c(&sk, user, b"a1", b"w-1", false, 0, 0);
        let (_, _, state) = studio::commission_info(s(b"w-1"));
        assert!(state == 1, 1);
        // opere senza commissione (Founder) non hanno questo limite: lo gestisce il sito
        mint_c(&sk, user, b"f1", b"", false, 0, 0);
        mint_c(&sk, user, b"f2", b"", false, 0, 0);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 12, location = maison::studio)]
    fun empty_commission_id_cannot_be_paid(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        start_c(&sk, user, b"", 0);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 12, location = maison::studio)]
    fun empty_artwork_id_cannot_be_minted(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"", b"", false, 0, 0);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    fun ids_of_64_bytes_ok(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        let id = repeat(b"j", 64);
        start_c(&sk, user, id, 0);
        mint_c(&sk, user, id, id, false, 0, 0);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 12, location = maison::studio)]
    fun commission_id_of_65_bytes_fails(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        start_c(&sk, user, repeat(b"j", 65), 0);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 12, location = maison::studio)]
    fun artwork_id_of_65_bytes_fails(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, repeat(b"j", 65), b"", false, 0, 0);
    }

    // =====================================================================
    // C. Eliminazione di un conio: il proprietario
    // =====================================================================

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    fun owner_burns_and_everything_is_cleaned(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_c(&sk, user, b"a1", b"", true, 500, 0);
        assert!(collection::count(coll()) == option::some(1), 0);
        studio::burn(user, tok);
        // niente resta all'indirizzo del token: né l'oggetto, né il token, né la royalty, né i nostri dati
        assert!(!object::is_object(tok), 1);
        assert!(!studio::is_artwork(tok) && !royalty::exists_at(tok), 2);
        assert!(option::is_none(&studio::token_of(s(b"a1"))), 3);
        assert!(studio::burned_token(s(b"a1")) == option::some(tok), 4);
        assert!(collection::count(coll()) == option::some(0), 5);
        assert!(event::was_event_emitted(&studio::burned_event(tok, s(b"a1"), @0x123)), 6);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    fun non_editable_artwork_can_be_burned(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_c(&sk, user, b"a1", b"", false, 0, 0);
        assert!(option::is_none(&studio::burned_token(s(b"a1"))), 0);
        studio::burn(user, tok);
        assert!(!object::is_object(tok), 1);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, stranger = @0x456)]
    #[expected_failure(abort_code = 9, location = maison::studio)]
    fun burn_by_non_owner_fails(fx: &signer, publisher: &signer, user: &signer, stranger: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_c(&sk, user, b"a1", b"", true, 0, 0);
        studio::burn(stranger, tok);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, buyer = @0x456)]
    fun after_sale_new_owner_can_burn(fx: &signer, publisher: &signer, user: &signer, buyer: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_c(&sk, user, b"a1", b"", true, 0, 0);
        object::transfer(user, obj(tok), @0x456);
        studio::burn(buyer, tok);
        assert!(!object::is_object(tok), 0);
        assert!(event::was_event_emitted(&studio::burned_event(tok, s(b"a1"), @0x456)), 1);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 9, location = maison::studio)]
    fun after_sale_creator_cannot_burn(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_c(&sk, user, b"a1", b"", true, 0, 0);
        object::transfer(user, obj(tok), @0x456);
        studio::burn(user, tok);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 11, location = maison::studio)]
    fun burn_then_edit_fails(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_c(&sk, user, b"a1", b"", true, 0, 0);
        studio::burn(user, tok);
        edit0(&sk, user, tok);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 11, location = maison::studio)]
    fun burn_twice_fails(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_c(&sk, user, b"a1", b"", true, 0, 0);
        studio::burn(user, tok);
        studio::burn(user, tok);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 11, location = maison::studio)]
    fun artwork_info_after_burn_fails(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_c(&sk, user, b"a1", b"", true, 0, 0);
        studio::burn(user, tok);
        studio::artwork_info(tok);
    }

    // Un'opera eliminata non torna: la firma di conio ancora valida non si può riusare...
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 16, location = maison::studio)]
    fun burn_then_replay_of_mint_signature_fails(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        let sig = mint_sig(&sk, @0x123, b"a1", b"", true, 0, 0);
        do_mint(user, b"a1", b"", true, 0, 0, sig);
        studio::burn(user, *option::borrow(&studio::token_of(s(b"a1"))));
        do_mint(user, b"a1", b"", true, 0, 0, sig);
    }

    // ...e nemmeno una firma nuova del sito la fa rinascere.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 16, location = maison::studio)]
    fun burn_then_fresh_mint_of_same_id_fails(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_c(&sk, user, b"a1", b"", true, 0, 0);
        studio::burn(user, tok);
        mint_c(&sk, user, b"a1", b"", false, 100, 0);
    }

    // Un oggetto qualunque (qui la collezione) non è un'opera: non si elimina.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 11, location = maison::studio)]
    fun foreign_object_cannot_be_burned(fx: &signer, publisher: &signer, user: &signer) {
        let _sk = key_setup(fx, publisher);
        studio::burn(user, object::object_address(&coll()));
    }

    #[test(fx = @aptos_framework, publisher = @maison)]
    #[expected_failure(abort_code = 11, location = maison::studio)]
    fun admin_cannot_burn_foreign_object(fx: &signer, publisher: &signer) {
        let _sk = key_setup(fx, publisher);
        studio::burn(publisher, object::object_address(&coll()));
    }

    // Il cassetto delle royalty non è un'opera: nemmeno l'amministratore lo può eliminare.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 11, location = maison::studio)]
    fun admin_cannot_burn_drawer(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", b"", true, 0, 0);
        studio::burn(publisher, studio::drawer_of(s(b"a1")));
    }

    // L'eliminazione di un'opera non tocca le altre.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    fun burn_touches_only_its_token(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        let t1 = mint_c(&sk, user, b"a1", b"", true, 0, 0);
        let t2 = mint_c(&sk, user, b"a2", b"", true, 0, 0);
        studio::burn(user, t1);
        assert!(studio::token_of(s(b"a2")) == option::some(t2) && object::owner(obj(t2)) == @0x123, 0);
        edit0(&sk, user, t2);
        assert!(token::name(obj(t2)) == s(b"New"), 1);
        assert!(collection::count(coll()) == option::some(1), 2);
    }

    // DA SAPERE: conta il proprietario DIRETTO. Un'opera chiusa in una "scatola" (un altro oggetto)
    // il proprietario non la elimina finché non la tira fuori; come per le modifiche.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 9, location = maison::studio)]
    fun token_inside_a_box_cannot_be_burned_directly(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_c(&sk, user, b"a1", b"", true, 0, 0);
        let box = object::create_object(@0x123);
        object::transfer(user, obj(tok), object::address_from_constructor_ref(&box));
        studio::burn(user, tok);
    }

    // =====================================================================
    // D. Eliminazione di un conio: l'amministratore NON può (decisione di progetto, 11 dic)
    // =====================================================================

    // L'amministratore non è il proprietario: non elimina l'opera di un altro.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 9, location = maison::studio)]
    fun admin_cannot_burn_someone_elses_token(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_c(&sk, user, b"a1", b"", false, 500, 0);
        studio::burn(publisher, tok);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 9, location = maison::studio)]
    fun admin_cannot_burn_editable_token(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_c(&sk, user, b"a1", b"", true, 0, 0);
        studio::burn(publisher, tok);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 9, location = maison::studio)]
    fun admin_cannot_burn_token_after_sale(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_c(&sk, user, b"a1", b"", false, 0, 0);
        object::transfer(user, obj(tok), @0x456);
        studio::burn(publisher, tok);
    }

    // Nemmeno dentro una "scatola" (per esempio un marketplace).
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 9, location = maison::studio)]
    fun admin_cannot_burn_token_inside_a_box(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_c(&sk, user, b"a1", b"", false, 0, 0);
        let box = object::address_from_constructor_ref(&object::create_object(@0x123));
        object::transfer(user, obj(tok), box);
        studio::burn(publisher, tok);
    }

    // Nemmeno in pausa: la pausa non dà all'amministratore nessun potere sulle opere.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 9, location = maison::studio)]
    fun admin_cannot_burn_while_paused(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_c(&sk, user, b"a1", b"", false, 0, 0);
        studio::set_paused(publisher, true);
        studio::burn(publisher, tok);
    }

    // Né il nuovo amministratore dopo il passaggio di consegne...
    #[test(fx = @aptos_framework, publisher = @maison, admin2 = @0x789, user = @0x123)]
    #[expected_failure(abort_code = 9, location = maison::studio)]
    fun new_admin_cannot_burn_after_handover(fx: &signer, publisher: &signer, admin2: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_c(&sk, user, b"a1", b"", false, 0, 0);
        handover(publisher, admin2);
        studio::burn(admin2, tok);
    }

    // ...né quello vecchio, né chi ha pubblicato il contratto.
    #[test(fx = @aptos_framework, publisher = @maison, admin2 = @0x789, user = @0x123)]
    #[expected_failure(abort_code = 9, location = maison::studio)]
    fun old_admin_cannot_burn_after_handover(fx: &signer, publisher: &signer, admin2: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_c(&sk, user, b"a1", b"", false, 0, 0);
        handover(publisher, admin2);
        studio::burn(publisher, tok);
    }

    // Il primo creatore, dopo aver venduto, non è più proprietario: vale come chiunque altro
    // (vedi after_sale_creator_cannot_burn). E un estraneo non diventa "amministratore" per bruciare.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, stranger = @0x456)]
    #[expected_failure(abort_code = 9, location = maison::studio)]
    fun stranger_cannot_burn_token_inside_a_box(fx: &signer, publisher: &signer, user: &signer, stranger: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_c(&sk, user, b"a1", b"", false, 0, 0);
        let box = object::address_from_constructor_ref(&object::create_object(@0x123));
        object::transfer(user, obj(tok), box);
        studio::burn(stranger, tok);
    }

    // L'amministratore è un wallet come gli altri: un'opera SUA la elimina, da proprietario.
    #[test(fx = @aptos_framework, publisher = @maison)]
    fun admin_burns_only_his_own_token(fx: &signer, publisher: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_c(&sk, publisher, b"a1", b"", false, 0, 0);
        studio::burn(publisher, tok);
        assert!(!object::is_object(tok), 0);
        assert!(event::was_event_emitted(&studio::burned_event(tok, s(b"a1"), @maison)), 1);
    }

    // Dopo un tentativo fallito dell'amministratore l'opera è intatta e il proprietario la tiene (o la elimina lui).
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    fun owner_keeps_control_whatever_admin_does(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_c(&sk, user, b"a1", b"", true, 0, 0);
        studio::set_paused(publisher, true);
        let (_, pk) = ed25519::generate_keys();
        studio::set_signer_key(publisher, ed25519::validated_public_key_to_bytes(&pk));
        assert!(studio::is_artwork(tok) && object::owner(obj(tok)) == @0x123, 0);
        assert!(studio::token_of(s(b"a1")) == option::some(tok), 1);
        studio::burn(user, tok);
        assert!(!object::is_object(tok), 2);
    }

    // =====================================================================
    // E. Royalty: 2,5% della Maison + creatore, nel cassetto dell'opera
    // =====================================================================

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, anyone = @0x456)]
    fun royalties_are_split_between_maison_and_creator(fx: &signer, publisher: &signer, user: &signer, anyone: &signer) {
        let sk = key_setup(fx, publisher);
        let _ = anyone;                    // v5: chi non è il titolare non ritira (vedi v5_tests)
        let tok = mint_c(&sk, user, b"a1", b"", false, 500, 0);
        let drawer = studio::drawer_of(s(b"a1"));
        let r = option::destroy_some(token::royalty(obj(tok)));
        assert!(royalty::numerator(&r) == 750 && royalty::denominator(&r) == 10000, 0);
        assert!(royalty::payee_address(&r) == drawer, 1);
        let (d, creator, maison_bps, creator_bps, _) = studio::royalty_info(s(b"a1"));
        assert!(d == drawer && creator == @0x123 && maison_bps == 250 && creator_bps == 500, 2);

        fund(@0x456, 1);                   // uno qualunque: non riceve niente
        pay(drawer, 7500);
        studio::withdraw_royalties(user, s(b"a1"), apt());   // v5: solo il titolare
        // 250 : 500 -> un terzo alla Maison, due terzi al creatore; a 0x456 niente
        assert!(bal(@maison) == 2500 && bal(@0x123) == 5000 && bal(drawer) == 0 && bal(@0x456) == 1, 3);
        assert!(event::was_event_emitted(&studio::royalty_withdrawn_event(
            s(b"a1"), @0xa, @maison, 2500, @0x123, 5000, @0x123)), 4);
    }

    // Arrotondamento: quello che non si divide va al creatore; non resta e non si perde nulla.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    fun royalty_rounding_goes_to_creator(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", b"", false, 1000, 0);       // 250 : 1000 -> un quinto alla Maison
        let drawer = studio::drawer_of(s(b"a1"));
        pay(drawer, 7);
        studio::withdraw_royalties(user, s(b"a1"), apt());
        assert!(bal(@maison) == 1 && bal(@0x123) == 6 && bal(drawer) == 0, 0);
        pay(drawer, 1);
        studio::withdraw_royalties(user, s(b"a1"), apt());
        assert!(bal(@maison) == 1 && bal(@0x123) == 7 && bal(drawer) == 0, 1);
        // cifre enormi: nessun overflow (il conto è a 128 bit)
        pay(drawer, 10000000000000000000);
        studio::withdraw_royalties(user, s(b"a1"), apt());
        assert!(bal(@maison) == 2000000000000000001 && bal(@0x123) == 8000000000000000007, 2);
    }

    // Royalty del creatore 0: tutto alla Maison.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    fun zero_creator_royalty_all_to_maison(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", b"", false, 0, 0);
        pay(studio::drawer_of(s(b"a1")), 999);
        studio::withdraw_royalties(user, s(b"a1"), apt());
        assert!(bal(@maison) == 999 && bal(@0x123) == 0, 0);
    }

    // I marketplace pagano con le funzioni "vecchie" (Coin) o nuove (FungibleAsset): arriva sempre al cassetto.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, market = @0x456)]
    fun royalties_paid_as_coin_or_fa_both_arrive(fx: &signer, publisher: &signer, user: &signer, market: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", b"", false, 250, 0);        // 250 : 250 -> metà e metà
        let drawer = studio::drawer_of(s(b"a1"));
        fund(@0x456, 1000);
        coin::transfer<AptosCoin>(market, drawer, 100);                       // Coin
        aptos_account::transfer(market, drawer, 200);                         // conto Aptos
        primary_fungible_store::transfer(market, apt(), drawer, 300);         // FungibleAsset
        assert!(bal(drawer) == 600 && primary_fungible_store::balance(drawer, apt()) == 600, 0);
        studio::withdraw_royalties(user, s(b"a1"), apt());   // v5: solo il titolare
        assert!(bal(@maison) == 300 && bal(@0x123) == 300 && bal(drawer) == 0 && bal(@0x456) == 400, 1);
    }

    // Dopo la vendita la quota del creatore va ancora al PRIMO creatore, non al nuovo proprietario.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, buyer = @0x456)]
    fun creator_share_stays_with_first_creator_after_sale(fx: &signer, publisher: &signer, user: &signer, buyer: &signer) {
        let sk = key_setup(fx, publisher);
        let _ = buyer;                     // v5: chi ha comprato il token non ritira (non è il titolare)
        let tok = mint_c(&sk, user, b"a1", b"", false, 750, 0);
        object::transfer(user, obj(tok), @0x456);
        pay(studio::drawer_of(s(b"a1")), 1000);
        studio::withdraw_royalties(user, s(b"a1"), apt());   // v5: il titolare resta il primo creatore
        assert!(bal(@maison) == 250 && bal(@0x123) == 750 && bal(@0x456) == 0, 0);
    }

    // Dopo il passaggio di consegne la quota della Maison va al nuovo amministratore.
    #[test(fx = @aptos_framework, publisher = @maison, admin2 = @0x789, user = @0x123)]
    fun maison_share_follows_admin(fx: &signer, publisher: &signer, admin2: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", b"", false, 250, 0);
        handover(publisher, admin2);
        pay(studio::drawer_of(s(b"a1")), 1000);
        studio::withdraw_royalties(user, s(b"a1"), apt());
        assert!(bal(@0x789) == 500 && bal(@maison) == 0 && bal(@0x123) == 500, 0);
    }

    // Ogni opera ha il suo cassetto: il ritiro di una non tocca i fondi dell'altra.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, other = @0x456)]
    fun each_artwork_has_its_own_drawer(fx: &signer, publisher: &signer, user: &signer, other: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", b"", false, 250, 0);
        mint_c(&sk, other, b"a2", b"", false, 750, 0);
        let (d1, d2) = (studio::drawer_of(s(b"a1")), studio::drawer_of(s(b"a2")));
        assert!(d1 != d2, 0);
        pay(d1, 100);
        pay(d2, 1000);
        studio::withdraw_royalties(user, s(b"a1"), apt());
        assert!(bal(@maison) == 50 && bal(@0x123) == 50 && bal(d2) == 1000, 1);
        studio::withdraw_royalties(other, s(b"a2"), apt());
        assert!(bal(@maison) == 300 && bal(@0x456) == 750 && bal(@0x123) == 50, 2);
    }

    // Token eliminato con royalty ancora nel cassetto: i fondi NON restano bloccati.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    fun drawer_can_be_emptied_after_burn(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_c(&sk, user, b"a1", b"", false, 250, 0);
        let drawer = studio::drawer_of(s(b"a1"));
        pay(drawer, 400);
        studio::burn(user, tok);
        assert!(bal(drawer) == 400, 0);
        studio::withdraw_royalties(user, s(b"a1"), apt());
        assert!(bal(@maison) == 200 && bal(@0x123) == 200 && bal(drawer) == 0, 1);
        // anche quello che arrivasse DOPO l'eliminazione (una vendita in ritardo) si ritira
        pay(drawer, 10);
        studio::withdraw_royalties(user, s(b"a1"), apt());
        assert!(bal(@maison) == 205 && bal(@0x123) == 205, 2);
        let (_, creator, _, _, _) = studio::royalty_info(s(b"a1"));
        assert!(creator == @0x123, 3);
    }

    // Studio v6 (19 dic): venduta, il nuovo proprietario NON la elimina se il diritto di royalty è ancora del
    // creatore (le royalty future del creatore sparirebbero).
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, buyer = @0x456)]
    #[expected_failure(abort_code = 34, location = maison::studio)]
    fun buyer_cannot_burn_while_creator_holds_the_right(fx: &signer, publisher: &signer, user: &signer, buyer: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_c(&sk, user, b"a1", b"", false, 250, 0);
        object::transfer(user, obj(tok), @0x456);
        studio::burn(buyer, tok);
    }

    // Senza royalty del creatore il diritto non rende nulla: il nuovo proprietario può eliminarla, e la quota
    // della Maison già arrivata resta ritirabile.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, buyer = @0x456)]
    fun drawer_can_be_emptied_after_burn_by_buyer(fx: &signer, publisher: &signer, user: &signer, buyer: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_c(&sk, user, b"a1", b"", false, 0, 0);
        pay(studio::drawer_of(s(b"a1")), 400);
        object::transfer(user, obj(tok), @0x456);
        studio::burn(buyer, tok);
        studio::withdraw_maison_royalties(publisher, s(b"a1"));
        assert!(bal(@maison) == 400 && bal(@0x123) == 0 && bal(@0x456) == 0, 0);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 18, location = maison::studio)]
    fun empty_drawer_cannot_be_withdrawn(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", b"", false, 250, 0);
        fund(@0x123, 1);                   // APT esiste come moneta, ma il cassetto è vuoto
        studio::withdraw_royalties(user, s(b"a1"), apt());
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 18, location = maison::studio)]
    fun second_withdraw_finds_nothing(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", b"", false, 250, 0);
        pay(studio::drawer_of(s(b"a1")), 400);
        studio::withdraw_royalties(user, s(b"a1"), apt());
        studio::withdraw_royalties(user, s(b"a1"), apt());
    }

    // Opera mai coniata: nessun cassetto, anche se qualcuno ha mandato fondi a quell'indirizzo.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 11, location = maison::studio)]
    fun withdraw_for_unminted_artwork_fails(fx: &signer, publisher: &signer, user: &signer) {
        let _sk = key_setup(fx, publisher);
        pay(studio::drawer_of(s(b"ghost")), 400);
        studio::withdraw_royalties(user, s(b"ghost"), apt());
    }

    // ...ma quei fondi non impediscono il conio e, a opera coniata, si dividono come royalty.
    // Nemmeno un "conto" creato apposta a quell'indirizzo (aptos_account::transfer lo crea) blocca il conio.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, griefer = @0x456)]
    fun funds_sent_before_mint_are_split_after_mint(fx: &signer, publisher: &signer, user: &signer, griefer: &signer) {
        let sk = key_setup(fx, publisher);
        let drawer = studio::drawer_of(s(b"a1"));
        pay(drawer, 300);
        fund(@0x456, 100);
        aptos_account::transfer(griefer, drawer, 100);
        assert!(account::exists_at(drawer), 0);
        mint_c(&sk, user, b"a1", b"", false, 250, 0);
        studio::withdraw_royalties(user, s(b"a1"), apt());
        assert!(bal(@maison) == 200 && bal(@0x123) == 200, 1);
    }

    // Il cassetto non si sposta: né chi ha pubblicato, né il creatore lo possono prendere.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 327683, location = aptos_framework::object)]
    fun publisher_cannot_take_drawer(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", b"", false, 250, 0);
        let drawer = object::address_to_object<object::ObjectCore>(studio::drawer_of(s(b"a1")));
        assert!(object::owner(drawer) == @0xffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff, 0);
        assert!(!object::owns(drawer, @maison) && !object::owns(drawer, house()) && !object::owns(drawer, @0x123), 1);
        object::transfer(publisher, drawer, @maison);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 327683, location = aptos_framework::object)]
    fun creator_cannot_take_drawer(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", b"", false, 250, 0);
        object::transfer(user, object::address_to_object<object::ObjectCore>(studio::drawer_of(s(b"a1"))), @0x123);
    }

    // ATTACCO TROVATO SCRIVENDO QUESTI TEST (e chiuso): su Aptos chi possiede un oggetto, anche
    // indirettamente, può prelevare dai suoi fondi. Chi ha pubblicato possiede la casa; se la casa
    // possedesse il cassetto, chi ha pubblicato svuoterebbe tutti i cassetti. Il cassetto è di nessuno.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 0x50008, location = aptos_framework::fungible_asset)]
    fun publisher_cannot_pull_from_drawer_directly(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", b"", false, 250, 0);
        let drawer = studio::drawer_of(s(b"a1"));
        pay(drawer, 400);
        let store = primary_fungible_store::primary_store(drawer, apt());
        aptos_framework::fungible_asset::transfer(publisher, store,
            primary_fungible_store::ensure_primary_store_exists(@maison, apt()), 400);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 0x50008, location = aptos_framework::fungible_asset)]
    fun creator_cannot_pull_from_drawer_directly(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", b"", false, 250, 0);
        let drawer = studio::drawer_of(s(b"a1"));
        pay(drawer, 400);
        let store = primary_fungible_store::primary_store(drawer, apt());
        aptos_framework::fungible_asset::transfer(user, store,
            primary_fungible_store::ensure_primary_store_exists(@0x123, apt()), 400);
    }

    // Lo stesso vale per chi diventa amministratore dopo: nessuna strada fuori da withdraw_royalties.
    #[test(fx = @aptos_framework, publisher = @maison, admin2 = @0x789, user = @0x123)]
    #[expected_failure(abort_code = 0x50008, location = aptos_framework::fungible_asset)]
    fun new_admin_cannot_pull_from_drawer_directly(fx: &signer, publisher: &signer, admin2: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", b"", false, 250, 0);
        handover(publisher, admin2);
        let drawer = studio::drawer_of(s(b"a1"));
        pay(drawer, 400);
        let store = primary_fungible_store::primary_store(drawer, apt());
        aptos_framework::fungible_asset::transfer(admin2, store,
            primary_fungible_store::ensure_primary_store_exists(@0x789, apt()), 400);
    }

    // =====================================================================
    // F. Pausa
    // =====================================================================

    #[test(fx = @aptos_framework, publisher = @maison)]
    fun pause_flag_and_event(fx: &signer, publisher: &signer) {
        let _sk = key_setup(fx, publisher);
        assert!(!studio::is_paused(), 0);
        studio::set_paused(publisher, true);
        assert!(studio::is_paused(), 1);
        assert!(event::was_event_emitted(&studio::paused_event(@maison, true)), 2);
        studio::set_paused(publisher, false);
        assert!(!studio::is_paused(), 3);
        assert!(event::was_event_emitted(&studio::paused_event(@maison, false)), 4);
    }

    #[test(fx = @aptos_framework, publisher = @maison, stranger = @0x456)]
    #[expected_failure(abort_code = 1, location = maison::studio)]
    fun stranger_cannot_pause(fx: &signer, publisher: &signer, stranger: &signer) {
        let _sk = key_setup(fx, publisher);
        studio::set_paused(stranger, true);
    }

    #[test(fx = @aptos_framework, publisher = @maison, stranger = @0x456)]
    #[expected_failure(abort_code = 1, location = maison::studio)]
    fun stranger_cannot_unpause(fx: &signer, publisher: &signer, stranger: &signer) {
        let _sk = key_setup(fx, publisher);
        studio::set_paused(publisher, true);
        studio::set_paused(stranger, false);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 17, location = maison::studio)]
    fun paused_blocks_start_work(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        fund(@0x123, 1000);
        studio::set_paused(publisher, true);
        start_c(&sk, user, b"w-1", 250);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 17, location = maison::studio)]
    fun paused_blocks_mint(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        studio::set_paused(publisher, true);
        mint_c(&sk, user, b"a1", b"", false, 0, 0);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 17, location = maison::studio)]
    fun paused_blocks_edit(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_c(&sk, user, b"a1", b"", true, 0, 0);
        studio::set_paused(publisher, true);
        edit0(&sk, user, tok);
    }

    // In pausa non si ferma MAI: rimborso, eliminazione (del proprietario), ritiro delle
    // royalty, chiave del sito, passaggio di consegne. Poi si riapre e tutto riparte.
    #[test(fx = @aptos_framework, publisher = @maison, admin2 = @0x789, user = @0x123)]
    fun paused_never_blocks_exits_and_admin(fx: &signer, publisher: &signer, admin2: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        fund(@0x123, 1000);
        start_c(&sk, user, b"w-1", 250);
        let t1 = mint_c(&sk, user, b"a1", b"", true, 250, 0);
        let t2 = mint_c(&sk, user, b"a2", b"", true, 250, 0);
        pay(studio::drawer_of(s(b"a1")), 100);

        studio::set_paused(publisher, true);
        studio::refund(publisher, s(b"w-1"));
        assert!(bal(@0x123) == 1000, 0);
        studio::withdraw_royalties(user, s(b"a1"), apt());
        assert!(bal(@0x123) == 1050 && bal(@maison) == 50, 1);
        studio::burn(user, t1);
        studio::burn(user, t2);
        let (sk2, pk2) = ed25519::generate_keys();
        studio::set_signer_key(publisher, ed25519::validated_public_key_to_bytes(&pk2));
        handover(publisher, admin2);
        assert!(studio::admin() == @0x789 && studio::is_paused(), 2);

        // riapre il nuovo amministratore, e tutto riparte (con la chiave nuova)
        studio::set_paused(admin2, false);
        start_c(&sk2, user, b"w-2", 100);
        let t3 = mint_c(&sk2, user, b"a3", b"w-2", true, 0, 0);
        edit0(&sk2, user, t3);
        assert!(bal(@0x789) == 100, 3);
    }

    #[test(fx = @aptos_framework, publisher = @maison, admin2 = @0x789)]
    #[expected_failure(abort_code = 1, location = maison::studio)]
    fun old_admin_cannot_pause_after_handover(fx: &signer, publisher: &signer, admin2: &signer) {
        let _sk = key_setup(fx, publisher);
        handover(publisher, admin2);
        studio::set_paused(publisher, true);
    }

    // ---------- guardiano di pausa: può SOLO mettere in pausa ----------

    #[test(fx = @aptos_framework, publisher = @maison, guard = @0xbee)]
    fun guardian_can_pause(fx: &signer, publisher: &signer, guard: &signer) {
        let _sk = key_setup(fx, publisher);
        assert!(option::is_none(&studio::guardian()), 0);
        studio::set_guardian(publisher, @0xbee);
        assert!(studio::guardian() == option::some(@0xbee), 1);
        assert!(event::was_event_emitted(&studio::guardian_event(@maison, option::some(@0xbee))), 2);
        studio::pause(guard);
        assert!(studio::is_paused(), 3);
        assert!(event::was_event_emitted(&studio::paused_event(@0xbee, true)), 4);   // l'evento dice chi
        studio::pause(guard);                              // già in pausa: resta in pausa, nessun errore
        assert!(studio::is_paused(), 5);
    }

    // La pausa del guardiano ferma davvero le azioni nuove.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, guard = @0xbee)]
    #[expected_failure(abort_code = 17, location = maison::studio)]
    fun guardian_pause_blocks_mint(fx: &signer, publisher: &signer, user: &signer, guard: &signer) {
        let sk = key_setup(fx, publisher);
        studio::set_guardian(publisher, @0xbee);
        studio::pause(guard);
        mint_c(&sk, user, b"a1", b"", false, 0, 0);
    }

    // Il guardiano NON toglie la pausa.
    #[test(fx = @aptos_framework, publisher = @maison, guard = @0xbee)]
    #[expected_failure(abort_code = 1, location = maison::studio)]
    fun guardian_cannot_unpause(fx: &signer, publisher: &signer, guard: &signer) {
        let _sk = key_setup(fx, publisher);
        studio::set_guardian(publisher, @0xbee);
        studio::pause(guard);
        studio::set_paused(guard, false);
    }

    // Nemmeno passando da set_paused(true): quella porta è solo dell'amministratore.
    #[test(fx = @aptos_framework, publisher = @maison, guard = @0xbee)]
    #[expected_failure(abort_code = 1, location = maison::studio)]
    fun guardian_cannot_use_set_paused(fx: &signer, publisher: &signer, guard: &signer) {
        let _sk = key_setup(fx, publisher);
        studio::set_guardian(publisher, @0xbee);
        studio::set_paused(guard, true);
    }

    // Il guardiano non ha NESSUN altro potere: uno per uno.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, guard = @0xbee)]
    #[expected_failure(abort_code = 1, location = maison::studio)]
    fun guardian_cannot_refund(fx: &signer, publisher: &signer, user: &signer, guard: &signer) {
        let sk = key_setup(fx, publisher);
        fund(@0x123, 1000);
        fund(@0xbee, 1000);
        start_c(&sk, user, b"w-1", 250);
        studio::set_guardian(publisher, @0xbee);
        studio::refund(guard, s(b"w-1"));
    }

    #[test(fx = @aptos_framework, publisher = @maison, guard = @0xbee)]
    #[expected_failure(abort_code = 1, location = maison::studio)]
    fun guardian_cannot_set_signer_key(fx: &signer, publisher: &signer, guard: &signer) {
        let _sk = key_setup(fx, publisher);
        studio::set_guardian(publisher, @0xbee);
        let (_, pk) = ed25519::generate_keys();
        studio::set_signer_key(guard, ed25519::validated_public_key_to_bytes(&pk));
    }

    #[test(fx = @aptos_framework, publisher = @maison, guard = @0xbee)]
    #[expected_failure(abort_code = 1, location = maison::studio)]
    fun guardian_cannot_offer_admin(fx: &signer, publisher: &signer, guard: &signer) {
        let _sk = key_setup(fx, publisher);
        studio::set_guardian(publisher, @0xbee);
        studio::offer_admin(guard, @0xbee);
    }

    #[test(fx = @aptos_framework, publisher = @maison, guard = @0xbee)]
    #[expected_failure(abort_code = 7, location = maison::studio)]
    fun guardian_cannot_take_admin(fx: &signer, publisher: &signer, guard: &signer) {
        let _sk = key_setup(fx, publisher);
        studio::set_guardian(publisher, @0xbee);
        studio::accept_admin(guard);
    }

    // Non può nominare un altro guardiano né restare al suo posto contro l'amministratore.
    #[test(fx = @aptos_framework, publisher = @maison, guard = @0xbee)]
    #[expected_failure(abort_code = 1, location = maison::studio)]
    fun guardian_cannot_set_guardian(fx: &signer, publisher: &signer, guard: &signer) {
        let _sk = key_setup(fx, publisher);
        studio::set_guardian(publisher, @0xbee);
        studio::set_guardian(guard, @0x456);
    }

    #[test(fx = @aptos_framework, publisher = @maison, guard = @0xbee)]
    #[expected_failure(abort_code = 1, location = maison::studio)]
    fun guardian_cannot_clear_guardian(fx: &signer, publisher: &signer, guard: &signer) {
        let _sk = key_setup(fx, publisher);
        studio::set_guardian(publisher, @0xbee);
        studio::clear_guardian(guard);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, guard = @0xbee)]
    #[expected_failure(abort_code = 9, location = maison::studio)]
    fun guardian_cannot_burn_someone_elses_token(fx: &signer, publisher: &signer, user: &signer, guard: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_c(&sk, user, b"a1", b"", false, 0, 0);
        studio::set_guardian(publisher, @0xbee);
        studio::burn(guard, tok);
    }

    // Senza guardiano, o da estraneo, pause è chiusa.
    #[test(fx = @aptos_framework, publisher = @maison, stranger = @0x456)]
    #[expected_failure(abort_code = 20, location = maison::studio)]
    fun stranger_cannot_pause_without_guardian(fx: &signer, publisher: &signer, stranger: &signer) {
        let _sk = key_setup(fx, publisher);
        studio::pause(stranger);
    }

    #[test(fx = @aptos_framework, publisher = @maison, stranger = @0x456)]
    #[expected_failure(abort_code = 20, location = maison::studio)]
    fun stranger_cannot_pause_with_guardian_set(fx: &signer, publisher: &signer, stranger: &signer) {
        let _sk = key_setup(fx, publisher);
        studio::set_guardian(publisher, @0xbee);
        studio::pause(stranger);
    }

    // L'amministratore mette in pausa anche da "pause", e toglie sempre la pausa del guardiano.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, guard = @0xbee)]
    fun admin_always_pauses_and_unpauses(fx: &signer, publisher: &signer, user: &signer, guard: &signer) {
        let sk = key_setup(fx, publisher);
        studio::pause(publisher);                          // anche senza guardiano
        assert!(studio::is_paused(), 0);
        assert!(event::was_event_emitted(&studio::paused_event(@maison, true)), 1);
        studio::set_paused(publisher, false);
        studio::set_guardian(publisher, @0xbee);
        studio::pause(guard);
        studio::set_paused(publisher, false);              // la pausa del guardiano la toglie l'amministratore
        assert!(!studio::is_paused(), 2);
        mint_c(&sk, user, b"a1", b"", false, 0, 0);
    }

    // L'amministratore cambia guardiano: quello vecchio non può più niente.
    #[test(fx = @aptos_framework, publisher = @maison, guard = @0xbee, guard2 = @0xbef)]
    #[expected_failure(abort_code = 20, location = maison::studio)]
    fun replaced_guardian_cannot_pause(fx: &signer, publisher: &signer, guard: &signer, guard2: &signer) {
        let _sk = key_setup(fx, publisher);
        studio::set_guardian(publisher, @0xbee);
        studio::set_guardian(publisher, @0xbef);
        assert!(studio::guardian() == option::some(@0xbef), 0);
        studio::pause(guard2);                             // il nuovo sì
        studio::set_paused(publisher, false);
        studio::pause(guard);                              // il vecchio no
    }

    #[test(fx = @aptos_framework, publisher = @maison, guard = @0xbee)]
    #[expected_failure(abort_code = 20, location = maison::studio)]
    fun cleared_guardian_cannot_pause(fx: &signer, publisher: &signer, guard: &signer) {
        let _sk = key_setup(fx, publisher);
        studio::set_guardian(publisher, @0xbee);
        studio::clear_guardian(publisher);
        assert!(option::is_none(&studio::guardian()), 0);
        assert!(event::was_event_emitted(&studio::guardian_event(@maison, option::none())), 1);
        studio::pause(guard);
    }

    #[test(fx = @aptos_framework, publisher = @maison, stranger = @0x456)]
    #[expected_failure(abort_code = 1, location = maison::studio)]
    fun stranger_cannot_set_guardian(fx: &signer, publisher: &signer, stranger: &signer) {
        let _sk = key_setup(fx, publisher);
        studio::set_guardian(stranger, @0x456);
    }

    // DA SAPERE (voluto): il guardiano NON cambia al passaggio di consegne. Resta in carica, e può ancora
    // mettere in pausa, finché il NUOVO amministratore non lo cambia o lo toglie. Così il sistema di
    // controllo continua a proteggere durante il passaggio; il peggio che un guardiano "ereditato" può fare
    // è una pausa, che il nuovo amministratore toglie subito (e poi toglie lui).
    #[test(fx = @aptos_framework, publisher = @maison, admin2 = @0x789, guard = @0xbee)]
    fun guardian_survives_admin_handover_until_new_admin_changes_it(
        fx: &signer, publisher: &signer, admin2: &signer, guard: &signer,
    ) {
        let _sk = key_setup(fx, publisher);
        studio::set_guardian(publisher, @0xbee);
        handover(publisher, admin2);
        assert!(studio::guardian() == option::some(@0xbee), 0);
        studio::pause(guard);
        assert!(studio::is_paused(), 1);
        studio::set_paused(admin2, false);
        studio::clear_guardian(admin2);
        assert!(option::is_none(&studio::guardian()) && !studio::is_paused(), 2);
    }

    // Il vecchio amministratore, dopo il passaggio, non tocca più il guardiano né la pausa.
    #[test(fx = @aptos_framework, publisher = @maison, admin2 = @0x789)]
    #[expected_failure(abort_code = 1, location = maison::studio)]
    fun old_admin_cannot_set_guardian_after_handover(fx: &signer, publisher: &signer, admin2: &signer) {
        let _sk = key_setup(fx, publisher);
        handover(publisher, admin2);
        studio::set_guardian(publisher, @maison);
    }

    #[test(fx = @aptos_framework, publisher = @maison, admin2 = @0x789)]
    #[expected_failure(abort_code = 20, location = maison::studio)]
    fun old_admin_cannot_pause_via_pause_after_handover(fx: &signer, publisher: &signer, admin2: &signer) {
        let _sk = key_setup(fx, publisher);
        handover(publisher, admin2);
        studio::pause(publisher);
    }

    // La pausa del guardiano non ferma le uscite: rimborso, eliminazione, ritiro delle royalty.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, guard = @0xbee)]
    fun guardian_pause_never_blocks_exits(fx: &signer, publisher: &signer, user: &signer, guard: &signer) {
        let sk = key_setup(fx, publisher);
        fund(@0x123, 1000);
        start_c(&sk, user, b"w-1", 250);
        let tok = mint_c(&sk, user, b"a1", b"", false, 250, 0);
        pay(studio::drawer_of(s(b"a1")), 100);
        studio::set_guardian(publisher, @0xbee);
        studio::pause(guard);
        studio::refund(publisher, s(b"w-1"));
        studio::withdraw_royalties(user, s(b"a1"), apt());
        studio::burn(user, tok);
        assert!(bal(@0x123) == 1050 && bal(@maison) == 50, 0);
    }

    // ---------- ritiro delle royalty: solo APT ----------

    // Una moneta diversa da APT (qui una moneta normale, senza trucchi) è rifiutata subito.
    // Le monete ostili e quelle con lista nera sono provate in audit_tests.move (a05-a16).
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 21, location = maison::studio)]
    fun withdraw_of_non_apt_asset_fails(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", b"", false, 250, 0);
        pay(studio::drawer_of(s(b"a1")), 100);
        let cref = object::create_named_object(publisher, b"usdx");
        primary_fungible_store::create_primary_store_enabled_fungible_asset(&cref, option::none(),
            s(b"USD X"), s(b"USDX"), 6, s(b""), s(b""));
        let usdx = object::object_from_constructor_ref<Metadata>(&cref);
        let mint_ref = aptos_framework::fungible_asset::generate_mint_ref(&cref);
        primary_fungible_store::mint(&mint_ref, studio::drawer_of(s(b"a1")), 500);
        studio::withdraw_royalties(user, s(b"a1"), usdx);
    }

    // =====================================================================
    // G. Letture
    // =====================================================================

    #[test(fx = @aptos_framework, publisher = @maison)]
    fun admin_views(fx: &signer, publisher: &signer) {
        let _sk = key_setup(fx, publisher);
        assert!(vector::length(&studio::signer_key()) == 32, 0);
        assert!(option::is_none(&studio::pending_admin()), 1);
        studio::offer_admin(publisher, @0x789);
        assert!(studio::pending_admin() == option::some(@0x789), 2);
        assert!(!studio::work_refunded(s(b"nope")) && option::is_none(&studio::work_paid(s(b"nope"))), 3);
        assert!(option::is_none(&studio::burned_token(s(b"nope"))) && !studio::is_artwork(@0x1), 4);
    }

    #[test(fx = @aptos_framework, publisher = @maison)]
    #[expected_failure(abort_code = 13, location = maison::studio)]
    fun commission_info_of_unknown_fails(fx: &signer, publisher: &signer) {
        let _sk = key_setup(fx, publisher);
        studio::commission_info(s(b"nope"));
    }

    #[test(fx = @aptos_framework, publisher = @maison)]
    #[expected_failure(abort_code = 11, location = maison::studio)]
    fun royalty_info_of_unminted_fails(fx: &signer, publisher: &signer) {
        let _sk = key_setup(fx, publisher);
        studio::royalty_info(s(b"nope"));
    }
}
