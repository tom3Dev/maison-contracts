// Versione 3: il disegno sulla catena (risorsa Canvas nel token, sha3-256 coperto dalla firma del sito).
// Ogni test o mostra che la cosa funziona, o dimostra un attacco fallito (expected_failure con codice e modulo).
#[test_only]
module maison::canvas_tests {
    use std::hash;
    use std::option;
    use std::signer;
    use std::string::utf8;
    use std::vector;
    use aptos_std::ed25519;
    use aptos_framework::account;
    use aptos_framework::chain_id;
    use aptos_framework::event;
    use aptos_framework::timestamp;
    use maison::studio;

    // Disegno di prova (mint.TEST_CANVAS = 0x01 + zlib(SVG)) e il suo sha3-256.
    const CANVAS: vector<u8> = x"0178da1d8b4b0ac0200c05af12720093fe36455df42a22add01f2ac6debeb5f0606098a75359a11efb990c6e39df3391882819d41557ea9999be02a1042fcb550d3230746d68b50bd1ed1edca72704f7fc88064724abdbcfbe93981bde";
    const CANVAS_HASH: vector<u8> = x"8eb0314ecf609db2ffbc79b2a046c287d00c12b68abda825555f71802e1ad1f1";
    const CHAIN: u8 = 4;
    const URI: vector<u8> = b"https://maisonapt.app/m";

    fun setup(fx: &signer, publisher: &signer): ed25519::SecretKey {
        timestamp::set_time_has_started_for_testing(fx);
        timestamp::update_global_time_for_test_secs(1000);
        chain_id::initialize_for_test(fx, CHAIN);
        account::create_account_for_test(signer::address_of(publisher));
        studio::init_for_test(publisher);
        let (sk, pk) = ed25519::generate_keys();
        studio::set_signer_key(publisher, ed25519::validated_public_key_to_bytes(&pk));
        sk
    }

    fun sign(sk: &ed25519::SecretKey, msg: vector<u8>): vector<u8> {
        ed25519::signature_to_bytes(&ed25519::sign_arbitrary_bytes(sk, msg))
    }

    fun mint_msg(who: address, id: vector<u8>, h: vector<u8>): vector<u8> {
        studio::mint_message(h, CHAIN, who, utf8(id), utf8(b""), utf8(b"Title"), utf8(b"Desc"), utf8(URI),
            true, 0, 0, 2000)
    }

    // Conia `id` con il disegno `canvas`, firmato per lo hash `h` (di solito sha3-256 di canvas).
    fun mint_with(sk: &ed25519::SecretKey, user: &signer, id: vector<u8>, canvas: vector<u8>, h: vector<u8>): address {
        let sig = sign(sk, mint_msg(signer::address_of(user), id, h));
        studio::mint(user, canvas, utf8(id), utf8(b""), utf8(b"Title"), utf8(b"Desc"), utf8(URI), true, 0, 0, 2000, sig);
        *option::borrow(&studio::token_of(utf8(id)))
    }

    fun edit_with(sk: &ed25519::SecretKey, user: &signer, tok: address, n: u64, canvas: vector<u8>, h: vector<u8>) {
        let msg = studio::edit_message(h, CHAIN, signer::address_of(user), tok, n, utf8(b"New"), utf8(b"New desc"),
            utf8(URI), 0, 2000);
        studio::edit(user, canvas, tok, utf8(b"New"), utf8(b"New desc"), utf8(URI), 0, 2000, sign(sk, msg));
    }

    // n byte di disegno: 0x01 e poi n-1 byte qualsiasi.
    fun blob(n: u64): vector<u8> {
        let v = vector[1u8];
        let i = 1;
        while (i < n) { vector::push_back(&mut v, ((i % 251) as u8)); i = i + 1; };
        v
    }

    // Il conio scrive il disegno firmato nel token; la vista lo restituisce uguale; l'evento ne porta lo hash.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    fun c1_mint_writes_the_canvas(fx: &signer, publisher: &signer, user: &signer) {
        let sk = setup(fx, publisher);
        account::create_account_for_test(@0x123);
        assert!(hash::sha3_256(CANVAS) == CANVAS_HASH, 0);   // lo stesso sha3-256 di hashlib in mint.py
        let tok = mint_with(&sk, user, b"a1", CANVAS, CANVAS_HASH);
        assert!(studio::canvas_of(tok) == CANVAS, 1);
        assert!(event::was_event_emitted(&studio::painted_event(tok, CANVAS_HASH, 0)), 2);
    }

    // Un disegno diverso da quello firmato non entra: la firma vale per QUEL disegno.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 3, location = maison::studio)]
    fun c2_mint_with_another_canvas_rejected(fx: &signer, publisher: &signer, user: &signer) {
        let sk = setup(fx, publisher);
        account::create_account_for_test(@0x123);
        let other = CANVAS;
        vector::push_back(&mut other, 0);
        mint_with(&sk, user, b"a1", other, CANVAS_HASH);
    }

    // Nemmeno firmando lo hash del disegno vuoto si conia senza disegno.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 22, location = maison::studio)]
    fun c3_mint_without_canvas_rejected(fx: &signer, publisher: &signer, user: &signer) {
        let sk = setup(fx, publisher);
        account::create_account_for_test(@0x123);
        mint_with(&sk, user, b"a1", vector[], hash::sha3_256(vector[]));
    }

    // Il limite: 60.000 byte entrano...
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    fun c4_mint_at_the_limit_accepted(fx: &signer, publisher: &signer, user: &signer) {
        let sk = setup(fx, publisher);
        account::create_account_for_test(@0x123);
        let big = blob(60000);
        let tok = mint_with(&sk, user, b"a1", big, hash::sha3_256(big));
        assert!(vector::length(&studio::canvas_of(tok)) == 60000, 0);
    }

    // ...uno in più no, anche se firmato.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 22, location = maison::studio)]
    fun c5_mint_over_the_limit_rejected(fx: &signer, publisher: &signer, user: &signer) {
        let sk = setup(fx, publisher);
        account::create_account_for_test(@0x123);
        let big = blob(60001);
        mint_with(&sk, user, b"a1", big, hash::sha3_256(big));
    }

    // Le pennellate compatte (0x02) entrano, fino al limite.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    fun c5b_strokes_format_accepted(fx: &signer, publisher: &signer, user: &signer) {
        let sk = setup(fx, publisher);
        account::create_account_for_test(@0x123);
        let big = blob(60000);
        *vector::borrow_mut(&mut big, 0) = 2;
        let tok = mint_with(&sk, user, b"a1", big, hash::sha3_256(big));
        assert!(*vector::borrow(&studio::canvas_of(tok), 0) == 2, 0);
    }

    // Un formato sconosciuto (né 0x01 né 0x02) non entra, anche se firmato.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 22, location = maison::studio)]
    fun c6_unknown_format_rejected(fx: &signer, publisher: &signer, user: &signer) {
        let sk = setup(fx, publisher);
        account::create_account_for_test(@0x123);
        let odd = x"03aabbcc";
        mint_with(&sk, user, b"a1", odd, hash::sha3_256(odd));
    }

    // Nemmeno lo zero.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 22, location = maison::studio)]
    fun c6b_format_zero_rejected(fx: &signer, publisher: &signer, user: &signer) {
        let sk = setup(fx, publisher);
        account::create_account_for_test(@0x123);
        let odd = x"00aabbcc";
        mint_with(&sk, user, b"a1", odd, hash::sha3_256(odd));
    }

    // Una modifica con un disegno 0x02 oltre il limite non entra.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 22, location = maison::studio)]
    fun c6c_edit_over_the_limit_rejected(fx: &signer, publisher: &signer, user: &signer) {
        let sk = setup(fx, publisher);
        account::create_account_for_test(@0x123);
        let tok = mint_with(&sk, user, b"a1", CANVAS, CANVAS_HASH);
        let big = blob(60001);
        *vector::borrow_mut(&mut big, 0) = 2;
        edit_with(&sk, user, tok, 0, big, hash::sha3_256(big));
    }

    // Una modifica con disegno nuovo lo sostituisce; l'evento dice quale modifica.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    fun c7_edit_replaces_the_canvas(fx: &signer, publisher: &signer, user: &signer) {
        let sk = setup(fx, publisher);
        account::create_account_for_test(@0x123);
        let tok = mint_with(&sk, user, b"a1", CANVAS, CANVAS_HASH);
        let next = blob(500);
        edit_with(&sk, user, tok, 0, next, hash::sha3_256(next));
        assert!(studio::canvas_of(tok) == next, 0);
        assert!(event::was_event_emitted(&studio::painted_event(tok, hash::sha3_256(next), 1)), 1);
    }

    // Una modifica del solo nome (disegno vuoto, firmato come tale) lascia il disegno com'era.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    fun c8_rename_keeps_the_canvas(fx: &signer, publisher: &signer, user: &signer) {
        let sk = setup(fx, publisher);
        account::create_account_for_test(@0x123);
        let tok = mint_with(&sk, user, b"a1", CANVAS, CANVAS_HASH);
        edit_with(&sk, user, tok, 0, vector[], hash::sha3_256(vector[]));
        assert!(studio::canvas_of(tok) == CANVAS, 0);
        assert!(!event::was_event_emitted(&studio::painted_event(tok, hash::sha3_256(vector[]), 1)), 1);
    }

    // Una firma per un disegno nuovo non si usa per una modifica senza disegno...
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 3, location = maison::studio)]
    fun c9_signed_repaint_cannot_drop_the_canvas(fx: &signer, publisher: &signer, user: &signer) {
        let sk = setup(fx, publisher);
        account::create_account_for_test(@0x123);
        let tok = mint_with(&sk, user, b"a1", CANVAS, CANVAS_HASH);
        let next = blob(500);
        edit_with(&sk, user, tok, 0, vector[], hash::sha3_256(next));
    }

    // ...e una firma del solo nome non fa entrare un disegno qualsiasi.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 3, location = maison::studio)]
    fun c10_signed_rename_cannot_paint(fx: &signer, publisher: &signer, user: &signer) {
        let sk = setup(fx, publisher);
        account::create_account_for_test(@0x123);
        let tok = mint_with(&sk, user, b"a1", CANVAS, CANVAS_HASH);
        edit_with(&sk, user, tok, 0, blob(500), hash::sha3_256(vector[]));
    }

    // L'eliminazione toglie anche il disegno: la vista non trova più niente.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 11, location = maison::studio)]
    fun c11_burn_removes_the_canvas(fx: &signer, publisher: &signer, user: &signer) {
        let sk = setup(fx, publisher);
        account::create_account_for_test(@0x123);
        let tok = mint_with(&sk, user, b"a1", CANVAS, CANVAS_HASH);
        studio::burn(user, tok);
        studio::canvas_of(tok);
    }

    // Una firma del contratto precedente (MINT_V3, senza hash del disegno) non vale più.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 3, location = maison::studio)]
    fun c12_old_domain_signature_rejected(fx: &signer, publisher: &signer, user: &signer) {
        let sk = setup(fx, publisher);
        account::create_account_for_test(@0x123);
        let msg = mint_msg(@0x123, b"a1", CANVAS_HASH);
        let n = vector::length(&msg);
        let old = vector[];
        let i = 0;
        while (i < n - 33) { vector::push_back(&mut old, *vector::borrow(&msg, i)); i = i + 1; };  // senza hash
        *vector::borrow_mut(&mut old, 13) = 0x33;   // "MAISON_MINT_V4" -> "MAISON_MINT_V3"
        assert!(vector::slice(&old, 0, 14) == b"MAISON_MINT_V3", 0);
        studio::mint(user, CANVAS, utf8(b"a1"), utf8(b""), utf8(b"Title"), utf8(b"Desc"), utf8(URI), true, 0, 0, 2000,
            sign(&sk, old));
    }

    // Lo stesso per la modifica: una firma EDIT_V2 (senza hash del disegno) non vale più.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 3, location = maison::studio)]
    fun c13_old_edit_domain_signature_rejected(fx: &signer, publisher: &signer, user: &signer) {
        let sk = setup(fx, publisher);
        account::create_account_for_test(@0x123);
        let tok = mint_with(&sk, user, b"a1", CANVAS, CANVAS_HASH);
        let empty = hash::sha3_256(vector[]);
        let msg = studio::edit_message(empty, CHAIN, @0x123, tok, 0, utf8(b"New"), utf8(b"New desc"), utf8(URI), 0, 2000);
        let old = vector::slice(&msg, 0, vector::length(&msg) - 33);   // senza hash
        *vector::borrow_mut(&mut old, 13) = 0x32;   // "MAISON_EDIT_V3" -> "MAISON_EDIT_V2"
        assert!(vector::slice(&old, 0, 14) == b"MAISON_EDIT_V2", 0);
        studio::edit(user, vector[], tok, utf8(b"New"), utf8(b"New desc"), utf8(URI), 0, 2000, sign(&sk, old));
    }

    // Anche nella modifica: un disegno oltre il limite o di formato sconosciuto non entra, anche se firmato.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 22, location = maison::studio)]
    fun c14_edit_over_the_limit_rejected(fx: &signer, publisher: &signer, user: &signer) {
        let sk = setup(fx, publisher);
        account::create_account_for_test(@0x123);
        let tok = mint_with(&sk, user, b"a1", CANVAS, CANVAS_HASH);
        let big = blob(60001);
        edit_with(&sk, user, tok, 0, big, hash::sha3_256(big));
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 22, location = maison::studio)]
    fun c15_edit_unknown_format_rejected(fx: &signer, publisher: &signer, user: &signer) {
        let sk = setup(fx, publisher);
        account::create_account_for_test(@0x123);
        let tok = mint_with(&sk, user, b"a1", CANVAS, CANVAS_HASH);
        let odd = x"00aabb";
        edit_with(&sk, user, tok, 0, odd, hash::sha3_256(odd));
    }

    // Ridipinto e poi solo il nome: resta il ridipinto.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    fun c16_repaint_then_rename_keeps_the_repaint(fx: &signer, publisher: &signer, user: &signer) {
        let sk = setup(fx, publisher);
        account::create_account_for_test(@0x123);
        let tok = mint_with(&sk, user, b"a1", CANVAS, CANVAS_HASH);
        let next = blob(700);
        edit_with(&sk, user, tok, 0, next, hash::sha3_256(next));
        edit_with(&sk, user, tok, 1, vector[], hash::sha3_256(vector[]));
        assert!(studio::canvas_of(tok) == next, 0);
    }
}
