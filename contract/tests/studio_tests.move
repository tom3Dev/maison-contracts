#[test_only]
module maison::studio_tests {

    // Disegno di prova (mint.TEST_CANVAS = 0x01 + zlib(SVG)) e il suo sha3-256.
    const CANVAS: vector<u8> = x"0178da1d8b4b0ac0200c05af12720093fe36455df42a22add01f2ac6debeb5f0606098a75359a11efb990c6e39df3391882819d41557ea9999be02a1042fcb550d3230746d68b50bd1ed1edca72704f7fc88064724abdbcfbe93981bde";
    const CANVAS_HASH: vector<u8> = x"8eb0314ecf609db2ffbc79b2a046c287d00c12b68abda825555f71802e1ad1f1";
    use std::option;
    use std::signer;
    use std::string::utf8;
    use aptos_std::ed25519;
    use aptos_framework::account;
    use aptos_framework::aptos_coin;
    use aptos_framework::aptos_coin::AptosCoin;
    use aptos_framework::chain_id;
    use aptos_framework::coin;
    use aptos_framework::object;
    use aptos_framework::primary_fungible_store;
    use aptos_framework::timestamp;
    use aptos_token_objects::collection::{Self, Collection};
    use aptos_token_objects::royalty;
    use aptos_token_objects::token::{Self, Token};
    use maison::studio;

    const CHAIN: u8 = 4;

    // Firmati in Python (mint.py, TEST_START / TEST_MINT / TEST_EDIT).
    const PY_PUBKEY: vector<u8> = x"79b5562e8fe654f94078b112e8a98ba7901f853ae695bed7e0e3910bad049664";
    const PY_START: vector<u8> = x"09b177fb6dbf0654b8cb62c3823b8c9587c93f2c8c66074d71b1e2fb5290006d20a404f41c4713ca19db70d122e02776364729a201630281c226aaf1de20ca05";
    const PY_MINT: vector<u8> = x"92f76cf3e3e5cca3af03de85b2821bc010be50f2ee53173ca0c04cf72e01af0b4f5e800551c90b23b5fdd32c8735a0cc454bb7567602295016c8f96484cc350c";
    const PY_LONG: vector<u8> = x"e726133a5d1dd1026fdbb5bfae4baf433560e6e443507857bfefa6274aec7bb36fdb0767b13e837dcb007518338e8c3e3d3146a3596ead30800251e8903e200a";
    const PY_EDIT: vector<u8> = x"226759b1434b21cf2d13d0fc95bf74cbce98efe55390841cd2c3f48eaada8739a96a4817368e54cab9bb775de5915038791eee02791f4b5a00fdfbd2cee69908";

    const URI: vector<u8> = b"https://maisonapt.app/m";

    // ---------- preparazione ----------

    fun start(fx: &signer, publisher: &signer) {
        timestamp::set_time_has_started_for_testing(fx);
        timestamp::update_global_time_for_test_secs(1000);
        chain_id::initialize_for_test(fx, CHAIN);
        account::create_account_for_test(signer::address_of(publisher));
        studio::init_for_test(publisher);
    }

    fun py_setup(fx: &signer, publisher: &signer) {
        start(fx, publisher);
        studio::set_signer_key(publisher, PY_PUBKEY);
    }

    fun key_setup(fx: &signer, publisher: &signer): ed25519::SecretKey {
        start(fx, publisher);
        let (sk, pk) = ed25519::generate_keys();
        studio::set_signer_key(publisher, ed25519::validated_public_key_to_bytes(&pk));
        sk
    }

    fun fund(addr: address, amount: u64) {
        account::create_account_for_test(addr);
        primary_fungible_store::deposit(addr, aptos_coin::mint_apt_fa_for_test(amount));
    }

    fun sign(sk: &ed25519::SecretKey, msg: vector<u8>): vector<u8> {
        ed25519::signature_to_bytes(&ed25519::sign_arbitrary_bytes(sk, msg))
    }

    fun mint_with(sk: &ed25519::SecretKey, user: &signer, chain: u8, id: vector<u8>,
                  editable: bool, royalty_bps: u64, fee: u64): address {
        let msg = studio::mint_message(CANVAS_HASH, chain, signer::address_of(user), utf8(id), utf8(b""), utf8(b"Title"),
            utf8(b"Desc"), utf8(URI), editable, royalty_bps, fee, 2000);
        studio::mint(user, CANVAS, utf8(id), utf8(b""), utf8(b"Title"), utf8(b"Desc"), utf8(URI),
            editable, royalty_bps, fee, 2000, sign(sk, msg));
        *option::borrow(&studio::token_of(utf8(id)))
    }

    fun edit_with(sk: &ed25519::SecretKey, user: &signer, tok: address, edit: u64, name: vector<u8>, fee: u64) {
        let msg = studio::edit_message(CANVAS_HASH, CHAIN, signer::address_of(user), tok, edit, utf8(name),
            utf8(b"New desc"), utf8(b"https://maisonapt.app/m2"), fee, 2000);
        studio::edit(user, CANVAS, tok, utf8(name), utf8(b"New desc"), utf8(b"https://maisonapt.app/m2"),
            fee, 2000, sign(sk, msg));
    }

    fun obj(a: address): object::Object<Token> { object::address_to_object<Token>(a) }

    fun house(): address { object::create_object_address(&@maison, b"maison-house") }

    fun coll(): address { collection::create_collection_address(&house(), &utf8(b"Maison.apt")) }

    fun py_mint(user: &signer, editable: bool, royalty_bps: u64, fee: u64) {
        studio::mint(user, CANVAS, utf8(b"ZXag4_IPagzY"), utf8(b"job-1"), utf8(b"The Whale's Song"),
            utf8(b"Painted by Giotto for Maison.apt."), utf8(b"https://maisonapt.app/api/meta?id=ZXag4_IPagzY"),
            editable, royalty_bps, fee, 2000, PY_MINT);
    }

    // ---------- firme Python: sito e contratto costruiscono gli stessi byte ----------

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    fun python_start_and_mint(fx: &signer, publisher: &signer, user: &signer) {
        py_setup(fx, publisher);
        fund(@0x123, 1000);
        studio::start_work(user, utf8(b"job-1"), 250, 2000, PY_START);
        assert!(studio::work_paid(utf8(b"job-1")) == option::some(@0x123), 0);
        py_mint(user, true, 500, 300);
        let tok = *option::borrow(&studio::token_of(utf8(b"ZXag4_IPagzY")));
        assert!(object::owner(obj(tok)) == @0x123, 1);
        assert!(token::collection_name(obj(tok)) == utf8(b"Maison.apt"), 2);
        assert!(token::name(obj(tok)) == utf8(b"The Whale's Song"), 3);
        assert!(coin::balance<AptosCoin>(@maison) == 550, 4);
        assert!(coin::balance<AptosCoin>(@0x123) == 450, 5);
        let (who, editable, edits) = studio::artwork_info(tok);
        assert!(who == @0x123 && editable && edits == 0, 6);
        let r = option::destroy_some(token::royalty(obj(tok)));
        // royalty del token = 2,5% della Maison + 5% del creatore, pagata al cassetto dell'opera
        assert!(royalty::numerator(&r) == 750 && royalty::denominator(&r) == 10000, 7);
        assert!(royalty::payee_address(&r) == studio::drawer_of(utf8(b"ZXag4_IPagzY")), 8);
        let (payer, paid, state) = studio::commission_info(utf8(b"job-1"));
        assert!(payer == @0x123 && paid == 250 && state == 1, 9);
    }

    #[test]
    fun python_edit_bytes_match() {
        let msg = studio::edit_message(CANVAS_HASH, CHAIN, @0x123, @0xabc, 0, utf8(b"New title"), utf8(b"Repainted."),
            utf8(b"https://maisonapt.app/m2"), 100, 2000);
        assert!(ed25519::signature_verify_strict(&ed25519::new_signature_from_bytes(PY_EDIT),
            &ed25519::new_unvalidated_public_key_from_bytes(PY_PUBKEY), msg), 0);
    }

    #[test]
    fun python_long_accented_text_bytes_match() {
        // descrizione di 229 byte (lunghezza su 2 byte) e titolo con accenti e trattino lungo
        let msg = studio::mint_message(CANVAS_HASH, CHAIN, @0x123, utf8(x"c3807274c3a82d32"), utf8(b""),
            utf8(x"43697474c3a02064276f726f20e28094207069c3b9206c756365"),
            utf8(x"c38820756e276f70657261206c756e67613a20636f6c6f72692c206c7563652065206d6172652e20636f6c6f72692c206c7563652065206d6172652e20636f6c6f72692c206c7563652065206d6172652e20636f6c6f72692c206c7563652065206d6172652e20636f6c6f72692c206c7563652065206d6172652e20636f6c6f72692c206c7563652065206d6172652e20636f6c6f72692c206c7563652065206d6172652e20636f6c6f72692c206c7563652065206d6172652e20636f6c6f72692c206c7563652065206d6172652e20636f6c6f72692c206c7563652065206d6172652e20"),
            utf8(b"https://maisonapt.app/api/meta?id=x"), false, 1000, 123456789, 2000);
        assert!(ed25519::signature_verify_strict(&ed25519::new_signature_from_bytes(PY_LONG),
            &ed25519::new_unvalidated_public_key_from_bytes(PY_PUBKEY), msg), 0);
    }

    // ---------- inizio lavoro ----------

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 5, location = maison::studio)]
    fun start_paid_twice_fails(fx: &signer, publisher: &signer, user: &signer) {
        py_setup(fx, publisher);
        fund(@0x123, 1000);
        studio::start_work(user, utf8(b"job-1"), 250, 2000, PY_START);
        studio::start_work(user, utf8(b"job-1"), 250, 2000, PY_START);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 3, location = maison::studio)]
    fun start_with_lower_fee_fails(fx: &signer, publisher: &signer, user: &signer) {
        py_setup(fx, publisher);
        studio::start_work(user, utf8(b"job-1"), 0, 2000, PY_START);
    }

    #[test(fx = @aptos_framework, publisher = @maison, thief = @0x456)]
    #[expected_failure(abort_code = 3, location = maison::studio)]
    fun start_signature_of_other_wallet_fails(fx: &signer, publisher: &signer, thief: &signer) {
        py_setup(fx, publisher);
        fund(@0x456, 1000);
        studio::start_work(thief, utf8(b"job-1"), 250, 2000, PY_START);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 3, location = maison::studio)]
    fun start_signature_cannot_mint(fx: &signer, publisher: &signer, user: &signer) {
        py_setup(fx, publisher);
        studio::mint(user, CANVAS, utf8(b"job-1"), utf8(b""), utf8(b"x"), utf8(b"x"), utf8(URI), false, 0, 250, 2000, PY_START);
    }

    // ---------- conio ----------

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 4, location = maison::studio)]
    fun same_artwork_twice_fails(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        mint_with(&sk, user, CHAIN, b"a1", false, 0, 0);
        mint_with(&sk, user, CHAIN, b"a1", false, 0, 0);
    }

    // La commissione job-1 l'ha pagata 0x123: un altro wallet non la può coniare (prima ancora della firma).
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, thief = @0x456)]
    #[expected_failure(abort_code = 15, location = maison::studio)]
    fun mint_signature_of_other_wallet_fails(fx: &signer, publisher: &signer, user: &signer, thief: &signer) {
        py_setup(fx, publisher);
        fund(@0x123, 1000);
        fund(@0x456, 1000);
        studio::start_work(user, utf8(b"job-1"), 250, 2000, PY_START);   // il conio Python è legato a job-1
        py_mint(thief, true, 500, 300);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 3, location = maison::studio)]
    fun mint_with_lower_fee_fails(fx: &signer, publisher: &signer, user: &signer) {
        py_setup(fx, publisher);
        fund(@0x123, 1000);
        studio::start_work(user, utf8(b"job-1"), 250, 2000, PY_START);   // il conio Python è legato a job-1
        py_mint(user, true, 500, 1);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 3, location = maison::studio)]
    fun mint_with_higher_royalty_fails(fx: &signer, publisher: &signer, user: &signer) {
        py_setup(fx, publisher);
        fund(@0x123, 1000);
        studio::start_work(user, utf8(b"job-1"), 250, 2000, PY_START);   // il conio Python è legato a job-1
        py_mint(user, true, 800, 300);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 3, location = maison::studio)]
    fun mint_changing_editable_fails(fx: &signer, publisher: &signer, user: &signer) {
        py_setup(fx, publisher);
        fund(@0x123, 1000);
        studio::start_work(user, utf8(b"job-1"), 250, 2000, PY_START);   // il conio Python è legato a job-1
        py_mint(user, false, 500, 300);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 8, location = maison::studio)]
    fun royalty_over_10_percent_fails_even_if_signed(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        mint_with(&sk, user, CHAIN, b"a1", false, 8000, 0);    // il sito "bucato" firma l'80%
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    fun zero_royalty_means_only_maison(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_with(&sk, user, CHAIN, b"a1", false, 0, 0);
        // royalty del creatore 0: resta solo il 2,5% della Maison
        let r = option::destroy_some(token::royalty(obj(tok)));
        assert!(royalty::numerator(&r) == 250 && royalty::denominator(&r) == 10000, 0);
        let (_, editable, _) = studio::artwork_info(tok);
        assert!(!editable, 1);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 2, location = maison::studio)]
    fun expired_authorization_fails(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        timestamp::update_global_time_for_test_secs(2001);
        mint_with(&sk, user, CHAIN, b"a1", false, 0, 0);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 3, location = maison::studio)]
    fun other_network_signature_fails(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        mint_with(&sk, user, 1, b"a1", false, 0, 0);    // firmata per mainnet, qui rete 4
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 6, location = maison::studio)]
    fun nothing_before_key_is_set(fx: &signer, publisher: &signer, user: &signer) {
        start(fx, publisher);
        studio::start_work(user, utf8(b"job-1"), 250, 2000, PY_START);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure]
    fun not_enough_apt_fails(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        fund(@0x123, 100);
        mint_with(&sk, user, CHAIN, b"a1", false, 0, 600);
    }

    // ---------- modifica ----------

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    fun owner_edits_editable_artwork(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        fund(@0x123, 1000);
        let tok = mint_with(&sk, user, CHAIN, b"a1", true, 700, 0);
        edit_with(&sk, user, tok, 0, b"Second", 100);
        edit_with(&sk, user, tok, 1, b"Third", 100);
        assert!(token::name(obj(tok)) == utf8(b"Third"), 0);
        assert!(token::description(obj(tok)) == utf8(b"New desc"), 1);
        assert!(token::uri(obj(tok)) == utf8(b"https://maisonapt.app/m2"), 2);
        assert!(coin::balance<AptosCoin>(@maison) == 200, 3);
        let (who, editable, edits) = studio::artwork_info(tok);
        assert!(who == @0x123 && editable && edits == 2, 4);
        // la royalty non cambia con le modifiche
        let r = option::destroy_some(token::royalty(obj(tok)));
        assert!(royalty::numerator(&r) == 950 && royalty::payee_address(&r) == studio::drawer_of(utf8(b"a1")), 5);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 3, location = maison::studio)]
    fun edit_signature_is_single_use(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_with(&sk, user, CHAIN, b"a1", true, 0, 0);
        let msg = studio::edit_message(CANVAS_HASH, CHAIN, @0x123, tok, 0, utf8(b"Second"), utf8(b"d"), utf8(URI), 0, 2000);
        let sig = sign(&sk, msg);
        studio::edit(user, CANVAS, tok, utf8(b"Second"), utf8(b"d"), utf8(URI), 0, 2000, sig);
        studio::edit(user, CANVAS, tok, utf8(b"Second"), utf8(b"d"), utf8(URI), 0, 2000, sig);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 10, location = maison::studio)]
    fun non_editable_cannot_be_edited(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_with(&sk, user, CHAIN, b"a1", false, 0, 0);
        edit_with(&sk, user, tok, 0, b"Second", 0);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, stranger = @0x456)]
    #[expected_failure(abort_code = 9, location = maison::studio)]
    fun only_owner_can_edit(fx: &signer, publisher: &signer, user: &signer, stranger: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_with(&sk, user, CHAIN, b"a1", true, 0, 0);
        edit_with(&sk, stranger, tok, 0, b"Mine", 0);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, buyer = @0x456)]
    fun after_sale_new_owner_can_edit(fx: &signer, publisher: &signer, user: &signer, buyer: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_with(&sk, user, CHAIN, b"a1", true, 500, 0);
        object::transfer(user, obj(tok), @0x456);
        edit_with(&sk, buyer, tok, 0, b"Buyer's", 0);
        assert!(token::name(obj(tok)) == utf8(b"Buyer's"), 0);
        let (who, _, edits) = studio::artwork_info(tok);
        assert!(who == @0x123 && edits == 1, 1);           // il primo creatore resta per sempre
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 9, location = maison::studio)]
    fun after_sale_creator_cannot_edit(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_with(&sk, user, CHAIN, b"a1", true, 500, 0);
        object::transfer(user, obj(tok), @0x456);
        edit_with(&sk, user, tok, 0, b"Creator's", 0);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 3, location = maison::studio)]
    fun edit_signature_for_other_token_fails(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        let a = mint_with(&sk, user, CHAIN, b"a1", true, 0, 0);
        let b = mint_with(&sk, user, CHAIN, b"a2", true, 0, 0);
        let msg = studio::edit_message(CANVAS_HASH, CHAIN, @0x123, a, 0, utf8(b"X"), utf8(b"d"), utf8(URI), 0, 2000);
        studio::edit(user, CANVAS, b, utf8(b"X"), utf8(b"d"), utf8(URI), 0, 2000, sign(&sk, msg));
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 11, location = maison::studio)]
    fun foreign_object_cannot_be_edited(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        edit_with(&sk, user, coll(), 0, b"X", 0);   // un oggetto che non è un'opera Maison
    }

    // ---------- amministrazione ----------

    #[test(fx = @aptos_framework, publisher = @maison)]
    #[expected_failure(abort_code = 65537, location = aptos_std::ed25519)]
    fun short_key_rejected(fx: &signer, publisher: &signer) {
        start(fx, publisher);
        studio::set_signer_key(publisher, x"0102");
    }

    #[test(fx = @aptos_framework, publisher = @maison)]
    #[expected_failure(abort_code = 6, location = maison::studio)]
    fun weak_key_rejected(fx: &signer, publisher: &signer) {
        start(fx, publisher);   // punto identità: 32 byte ma chiave debole
        studio::set_signer_key(publisher, x"0100000000000000000000000000000000000000000000000000000000000000");
    }

    #[test(fx = @aptos_framework, publisher = @maison, stranger = @0x456)]
    #[expected_failure(abort_code = 1, location = maison::studio)]
    fun stranger_cannot_set_key(fx: &signer, publisher: &signer, stranger: &signer) {
        start(fx, publisher);
        studio::set_signer_key(stranger, PY_PUBKEY);
    }

    #[test(fx = @aptos_framework, publisher = @maison, stranger = @0x456)]
    #[expected_failure(abort_code = 7, location = maison::studio)]
    fun stranger_cannot_take_admin(fx: &signer, publisher: &signer, stranger: &signer) {
        start(fx, publisher);
        studio::offer_admin(publisher, @0x999);
        studio::accept_admin(stranger);
    }

    #[test(fx = @aptos_framework, publisher = @maison, admin2 = @0x999, user = @0x123)]
    fun admin_handover_moves_payments(fx: &signer, publisher: &signer, admin2: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        studio::offer_admin(publisher, @0x999);
        studio::accept_admin(admin2);
        assert!(studio::admin() == @0x999, 0);
        fund(@0x123, 1000);
        fund(@0x999, 0);
        mint_with(&sk, user, CHAIN, b"a1", false, 0, 300);
        assert!(coin::balance<AptosCoin>(@0x999) == 300, 1);
    }

    #[test(fx = @aptos_framework, publisher = @maison, admin2 = @0x999)]
    #[expected_failure(abort_code = 1, location = maison::studio)]
    fun old_admin_loses_control(fx: &signer, publisher: &signer, admin2: &signer) {
        start(fx, publisher);
        studio::offer_admin(publisher, @0x999);
        studio::accept_admin(admin2);
        studio::set_signer_key(publisher, PY_PUBKEY);
    }

    // ---------- nessuno conia fuori dal contratto ----------

    #[test(fx = @aptos_framework, publisher = @maison)]
    #[expected_failure(abort_code = 327683, location = aptos_framework::object)]
    fun publisher_cannot_take_collection(fx: &signer, publisher: &signer) {
        start(fx, publisher);
        object::transfer_call(publisher, coll(), @maison);
    }

    #[test(fx = @aptos_framework, publisher = @maison)]
    #[expected_failure(abort_code = 327683, location = aptos_framework::object)]
    fun publisher_cannot_move_house(fx: &signer, publisher: &signer) {
        start(fx, publisher);
        object::transfer_call(publisher, house(), @0x456);
    }

    #[test(fx = @aptos_framework, publisher = @maison)]
    #[expected_failure]
    fun publisher_cannot_mint_as_collection_owner(fx: &signer, publisher: &signer) {
        start(fx, publisher);
        token::create_token_as_collection_owner(publisher, object::address_to_object<Collection>(coll()),
            utf8(b"fake"), utf8(b"Fake"), option::none(), utf8(b"https://evil.example"));
    }

    #[test(fx = @aptos_framework, publisher = @maison)]
    #[expected_failure]
    fun publisher_cannot_mint_as_creator(fx: &signer, publisher: &signer) {
        start(fx, publisher);
        token::create(publisher, utf8(b"Maison.apt"), utf8(b"fake"), utf8(b"Fake"),
            option::none(), utf8(b"https://evil.example"));
    }

    #[test(fx = @aptos_framework, publisher = @maison)]
    fun collection_locked_in_house(fx: &signer, publisher: &signer) {
        start(fx, publisher);
        let c = object::address_to_object<Collection>(coll());
        assert!(object::owner(c) == house(), 0);
        assert!(!object::ungated_transfer_allowed(c), 1);
        assert!(option::is_none(&royalty::get(c)), 2);
    }
}
