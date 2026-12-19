// Audit: tentativi di rompere maison::studio. Ogni test o dimostra un attacco fallito
// (expected_failure con codice e modulo precisi) o documenta un comportamento da conoscere.
#[test_only]
module maison::attack_tests {

    // Disegno di prova (mint.TEST_CANVAS = 0x01 + zlib(SVG)) e il suo sha3-256.
    const CANVAS: vector<u8> = x"0178da1d8b4b0ac0200c05af12720093fe36455df42a22add01f2ac6debeb5f0606098a75359a11efb990c6e39df3391882819d41557ea9999be02a1042fcb550d3230746d68b50bd1ed1edca72704f7fc88064724abdbcfbe93981bde";
    const CANVAS_HASH: vector<u8> = x"8eb0314ecf609db2ffbc79b2a046c287d00c12b68abda825555f71802e1ad1f1";
    use std::features;
    use std::option;
    use std::signer;
    use std::string::{Self, utf8, String};
    use std::vector;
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
    const URI: vector<u8> = b"https://maisonapt.app/m";
    const U64_MAX: u64 = 18446744073709551615;

    const PY_PUBKEY: vector<u8> = x"79b5562e8fe654f94078b112e8a98ba7901f853ae695bed7e0e3910bad049664";
    // PY_START di studio_tests con S sostituito da S + L (firma "malleata")
    const PY_START_MALLEATED: vector<u8> = x"09b177fb6dbf0654b8cb62c3823b8c9587c93f2c8c66074d71b1e2fb5290006d0d78fa5037aa2522f077687401da068b364729a201630281c226aaf1de20ca15";
    // byte prodotti da mint.py (scripts/gen_vectors.py) per i casi limite
    const PY_M1: vector<u8> = x"4d4149534f4e5f4d494e545f563404000000000000000000000000000000000000000000000000000000000000cafe000000000000000000000000000000000000000000000000000000000000001a00008001f09f8ea8f09f8ea8f09f8ea8f09f8ea8f09f8ea8f09f8ea8f09f8ea8f09f8ea8f09f8ea8f09f8ea8f09f8ea8f09f8ea8f09f8ea8f09f8ea8f09f8ea8f09f8ea8f09f8ea8f09f8ea8f09f8ea8f09f8ea8f09f8ea8f09f8ea8f09f8ea8f09f8ea8f09f8ea8f09f8ea8f09f8ea8f09f8ea8f09f8ea8f09f8ea8f09f8ea8f09f8ea88010c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a8c3a80178000000000000000000ffffffffffffffffffffffffffffffff208eb0314ecf609db2ffbc79b2a046c287d00c12b68abda825555f71802e1ad1f1";
    const PY_M1_NAME: vector<u8> = x"f09f8ea8f09f8ea8f09f8ea8f09f8ea8f09f8ea8f09f8ea8f09f8ea8f09f8ea8f09f8ea8f09f8ea8f09f8ea8f09f8ea8f09f8ea8f09f8ea8f09f8ea8f09f8ea8f09f8ea8f09f8ea8f09f8ea8f09f8ea8f09f8ea8f09f8ea8f09f8ea8f09f8ea8f09f8ea8f09f8ea8f09f8ea8f09f8ea8f09f8ea8f09f8ea8f09f8ea8f09f8ea8";
    const PY_M2: vector<u8> = x"4d4149534f4e5f4d494e545f563401000000000000000000000000000000000000000000000000000000000000cafeabababababababababababababababababababababababababababababababab016103772d317f6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e6e0008697066733a2f2f7801e80300000000000000000000000000000000000000000000208eb0314ecf609db2ffbc79b2a046c287d00c12b68abda825555f71802e1ad1f1";
    const PY_S1: vector<u8> = x"4d4149534f4e5f53544152545f563202000000000000000000000000000000000000000000000000000000000000cafe0000000000000000000000000000000000000000000000000000000000000123ac026a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a0100000000000000ffffffffffffffff";
    const PY_E1: vector<u8> = x"4d4149534f4e5f454449545f563304000000000000000000000000000000000000000000000000000000000000cafe0000000000000000000000000000000000000000000000000000000000000123ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff02c3a0000175ffffffffffffffff0100000000000000208eb0314ecf609db2ffbc79b2a046c287d00c12b68abda825555f71802e1ad1f1";

    // ---------- preparazione ----------

    fun start(fx: &signer, publisher: &signer) {
        timestamp::set_time_has_started_for_testing(fx);
        timestamp::update_global_time_for_test_secs(1000);
        chain_id::initialize_for_test(fx, CHAIN);
        account::create_account_for_test(signer::address_of(publisher));
        studio::init_for_test(publisher);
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

    fun mint_full(sk: &ed25519::SecretKey, user: &signer, id: vector<u8>, name: String, desc: String,
                  editable: bool, royalty_bps: u64, fee: u64, expires: u64): address {
        let msg = studio::mint_message(CANVAS_HASH, CHAIN, signer::address_of(user), utf8(id), utf8(b""), name, desc, utf8(URI),
            editable, royalty_bps, fee, expires);
        studio::mint(user, CANVAS, utf8(id), utf8(b""), name, desc, utf8(URI), editable, royalty_bps, fee, expires, sign(sk, msg));
        *option::borrow(&studio::token_of(utf8(id)))
    }

    fun mint_with(sk: &ed25519::SecretKey, user: &signer, id: vector<u8>,
                  editable: bool, royalty_bps: u64, fee: u64): address {
        mint_full(sk, user, id, utf8(b"Title"), utf8(b"Desc"), editable, royalty_bps, fee, 2000)
    }

    fun edit_sig(sk: &ed25519::SecretKey, who: address, tok: address, edit: u64, name: vector<u8>): vector<u8> {
        sign(sk, studio::edit_message(CANVAS_HASH, CHAIN, who, tok, edit, utf8(name), utf8(b"d"), utf8(URI), 0, 2000))
    }

    fun do_edit(user: &signer, tok: address, name: vector<u8>, sig: vector<u8>) {
        studio::edit(user, CANVAS, tok, utf8(name), utf8(b"d"), utf8(URI), 0, 2000, sig);
    }

    fun obj(a: address): object::Object<Token> { object::address_to_object<Token>(a) }
    fun house(): address { object::create_object_address(&@maison, b"maison-house") }
    fun coll(): address { collection::create_collection_address(&house(), &utf8(b"Maison.apt")) }
    fun coll_obj(): object::Object<Collection> { object::address_to_object<Collection>(coll()) }

    fun collection_owner_on(fx: &signer) {
        features::change_feature_flags_for_testing(fx, vector[features::get_collection_owner_feature()], vector[]);
        assert!(features::is_collection_owner_enabled(), 99);
    }

    fun repeat(piece: vector<u8>, n: u64): String {
        let out = vector::empty<u8>();
        while (n > 0) { vector::append(&mut out, piece); n = n - 1; };
        utf8(out)
    }

    // =====================================================================
    // A. Coniare fuori dal contratto
    // =====================================================================

    // Col flag "collection owner" ACCESO (lo e' gia' di default nei test; lo stato in mainnet non e' stato letto) chi pubblica non è il proprietario
    // diretto della collezione (lo è la Casa): ENOT_OWNER.
    #[test(fx = @aptos_framework, publisher = @maison)]
    #[expected_failure(abort_code = 0x40008, location = aptos_token_objects::token)]
    fun publisher_mint_as_collection_owner_flag_on(fx: &signer, publisher: &signer) {
        start(fx, publisher);
        collection_owner_on(fx);
        token::create_token_as_collection_owner(publisher, coll_obj(),
            utf8(b"fake"), utf8(b"Fake"), option::none(), utf8(b"https://evil.example"));
    }

    #[test(fx = @aptos_framework, publisher = @maison)]
    #[expected_failure(abort_code = 0x40008, location = aptos_token_objects::token)]
    fun publisher_named_mint_as_collection_owner_flag_on(fx: &signer, publisher: &signer) {
        start(fx, publisher);
        collection_owner_on(fx);
        token::create_named_token_as_collection_owner(publisher, coll_obj(),
            utf8(b"fake"), utf8(b"Fake"), option::none(), utf8(b"https://evil.example"));
    }

    #[test(fx = @aptos_framework, publisher = @maison)]
    #[expected_failure(abort_code = 0x40008, location = aptos_token_objects::token)]
    fun publisher_numbered_mint_as_collection_owner_flag_on(fx: &signer, publisher: &signer) {
        start(fx, publisher);
        collection_owner_on(fx);
        token::create_numbered_token_as_collection_owner(publisher, coll_obj(),
            utf8(b"fake"), utf8(b"Fake"), utf8(b""), option::none(), utf8(b"https://evil.example"));
    }

    // Passando l'oggetto collezione vero: ENOT_CREATOR (il creatore è la Casa).
    #[test(fx = @aptos_framework, publisher = @maison)]
    #[expected_failure(abort_code = 0x40002, location = aptos_token_objects::token)]
    fun publisher_mint_with_real_collection_object(fx: &signer, publisher: &signer) {
        start(fx, publisher);
        collection_owner_on(fx);
        token::create_token(publisher, coll_obj(),
            utf8(b"fake"), utf8(b"Fake"), option::none(), utf8(b"https://evil.example"));
    }

    #[test(fx = @aptos_framework, publisher = @maison, stranger = @0x456)]
    #[expected_failure(abort_code = 0x40002, location = aptos_token_objects::token)]
    fun stranger_named_mint_with_real_collection_object(fx: &signer, publisher: &signer, stranger: &signer) {
        start(fx, publisher);
        token::create_named_token_object(stranger, coll_obj(),
            utf8(b"fake"), utf8(b"Fake"), option::none(), utf8(b"https://evil.example"));
    }

    // Per nome: la collezione "Maison.apt" di chi pubblica non esiste (quella vera è della Casa).
    #[test(fx = @aptos_framework, publisher = @maison)]
    #[expected_failure(abort_code = 0x60002, location = aptos_framework::object)]
    fun publisher_mint_by_name(fx: &signer, publisher: &signer) {
        start(fx, publisher);
        token::create(publisher, utf8(b"Maison.apt"), utf8(b"fake"), utf8(b"Fake"),
            option::none(), utf8(b"https://evil.example"));
    }

    // La collezione non si sposta nemmeno passando dalla catena di proprietà (publisher -> Casa -> collezione).
    #[test(fx = @aptos_framework, publisher = @maison)]
    #[expected_failure(abort_code = 0x50003, location = aptos_framework::object)]
    fun publisher_cannot_move_collection_to_stranger(fx: &signer, publisher: &signer) {
        start(fx, publisher);
        object::transfer(publisher, coll_obj(), @0x456);
    }

    // INFORMATIVO (riesce, ed è inevitabile su Aptos): chiunque può creare UN'ALTRA collezione con lo
    // stesso nome "Maison.apt" sotto il proprio indirizzo. È un'altra collezione (altro indirizzo):
    // il token falso non è un'opera Maison per il contratto.
    #[test(fx = @aptos_framework, publisher = @maison, faker = @0x456)]
    #[expected_failure(abort_code = 11, location = maison::studio)]
    fun lookalike_collection_is_not_maison(fx: &signer, publisher: &signer, faker: &signer) {
        start(fx, publisher);
        collection::create_unlimited_collection(faker, utf8(b"copy"), utf8(b"Maison.apt"), option::none(),
            utf8(b"https://maisonapt.app"));
        let cref = token::create(faker, utf8(b"Maison.apt"), utf8(b"fake"), utf8(b"Fake"),
            option::some(royalty::create(80, 100, @0x456)), utf8(b"https://evil.example"));
        let fake = object::object_from_constructor_ref<Token>(&cref);
        assert!(token::collection_name(fake) == utf8(b"Maison.apt"), 0);           // stesso NOME
        assert!(object::object_address(&token::collection_object(fake)) != coll(), 1);  // altro INDIRIZZO
        assert!(collection::count(coll_obj()) == option::some(0), 2);              // la vera resta vuota
        studio::artwork_info(object::object_address(&fake));                        // E_NOT_MAISON
    }

    #[test(fx = @aptos_framework, publisher = @maison)]
    #[expected_failure(abort_code = 0x80001, location = aptos_framework::object)]
    fun init_twice_fails(fx: &signer, publisher: &signer) {
        start(fx, publisher);
        studio::init_for_test(publisher);
    }

    // =====================================================================
    // B. Royalty e opere non modificabili
    // =====================================================================

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    fun royalty_exactly_10_percent_ok(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_with(&sk, user, b"a1", false, 1000, 0);
        let r = option::destroy_some(token::royalty(obj(tok)));
        // 10% del creatore + 2,5% della Maison
        assert!(royalty::numerator(&r) == 1250 && royalty::denominator(&r) == 10000, 0);
        let (_, creator, maison_bps, creator_bps, _) = studio::royalty_info(utf8(b"a1"));
        assert!(creator == @0x123 && maison_bps == 250 && creator_bps == 1000, 1);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 8, location = maison::studio)]
    fun royalty_1001_bps_fails(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        mint_with(&sk, user, b"a1", false, 1001, 0);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 8, location = maison::studio)]
    fun royalty_u64_max_fails(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        mint_with(&sk, user, b"a1", false, U64_MAX, 0);
    }

    // Vendite, burn/unburn, passaggi dentro oggetti, modifiche: la royalty resta quella del conio
    // e il beneficiario resta il cassetto dell'opera (che paga il primo creatore e la Maison).
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, buyer = @0x456)]
    fun royalty_survives_everything_an_owner_can_do(fx: &signer, publisher: &signer, user: &signer, buyer: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_with(&sk, user, b"a1", true, 700, 0);
        let before = token::royalty(obj(tok));
        object::burn(user, obj(tok));
        do_edit(user, tok, b"while burnt", edit_sig(&sk, @0x123, tok, 0, b"while burnt"));
        object::unburn(user, obj(tok));
        let box = object::create_object(@0x123);
        object::transfer(user, obj(tok), object::address_from_constructor_ref(&box));
        object::transfer(user, obj(tok), @0x456);              // fuori dalla scatola, al compratore
        do_edit(buyer, tok, b"buyer", edit_sig(&sk, @0x456, tok, 1, b"buyer"));
        object::transfer(buyer, obj(tok), @0x123);
        assert!(token::royalty(obj(tok)) == before, 0);
        let r = option::destroy_some(token::royalty(obj(tok)));
        assert!(royalty::numerator(&r) == 950 && royalty::payee_address(&r) == studio::drawer_of(utf8(b"a1")), 1);
        let (_, creator, _, creator_bps, _) = studio::royalty_info(utf8(b"a1"));
        assert!(creator == @0x123 && creator_bps == 700, 3);
        let (who, editable, edits) = studio::artwork_info(tok);
        assert!(who == @0x123 && editable && edits == 2, 2);
    }

    // Royalty del creatore 0: sul token resta solo il 2,5% della Maison, niente sulla collezione,
    // anche dopo una vendita.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    fun zero_royalty_stays_maison_only(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_with(&sk, user, b"a1", true, 0, 0);
        do_edit(user, tok, b"x", edit_sig(&sk, @0x123, tok, 0, b"x"));
        object::transfer(user, obj(tok), @0x456);
        let r = option::destroy_some(token::royalty(obj(tok)));
        assert!(royalty::numerator(&r) == 250 && royalty::denominator(&r) == 10000, 0);
        assert!(royalty::exists_at(tok) && !royalty::exists_at(coll()), 1);
    }

    // Un'opera non modificabile resta tale anche per il nuovo proprietario.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, buyer = @0x456)]
    #[expected_failure(abort_code = 10, location = maison::studio)]
    fun non_editable_stays_non_editable_for_buyer(fx: &signer, publisher: &signer, user: &signer, buyer: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_with(&sk, user, b"a1", false, 0, 0);
        object::transfer(user, obj(tok), @0x456);
        do_edit(buyer, tok, b"x", edit_sig(&sk, @0x456, tok, 0, b"x"));
    }

    // Nemmeno l'amministratore (che ha la chiave del sito) può modificare l'opera di un altro.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 9, location = maison::studio)]
    fun admin_cannot_edit_someone_elses_artwork(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_with(&sk, user, b"a1", true, 0, 0);
        do_edit(publisher, tok, b"x", edit_sig(&sk, @maison, tok, 0, b"x"));
    }

    // =====================================================================
    // C. Modifica: catene di proprietà, firme riusate
    // =====================================================================

    // Token dentro un oggetto dell'utente (es. una vendita in deposito): l'utente NON può modificarlo.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 9, location = maison::studio)]
    fun indirect_owner_cannot_edit(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_with(&sk, user, b"a1", true, 0, 0);
        let box = object::create_object(@0x123);
        object::transfer(user, obj(tok), object::address_from_constructor_ref(&box));
        do_edit(user, tok, b"x", edit_sig(&sk, @0x123, tok, 0, b"x"));
    }

    // Firma di modifica n.0 superata da un'altra modifica: non vale più.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 3, location = maison::studio)]
    fun stale_edit_signature_fails(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_with(&sk, user, b"a1", true, 0, 0);
        let old = edit_sig(&sk, @0x123, tok, 0, b"old");
        do_edit(user, tok, b"new", edit_sig(&sk, @0x123, tok, 0, b"new"));
        do_edit(user, tok, b"old", old);
    }

    // Il venditore tiene una firma di modifica non usata; dopo la vendita il compratore non può usarla
    // (legata al wallet) e il venditore nemmeno (non è più proprietario).
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, buyer = @0x456)]
    #[expected_failure(abort_code = 3, location = maison::studio)]
    fun sellers_edit_signature_useless_to_buyer(fx: &signer, publisher: &signer, user: &signer, buyer: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_with(&sk, user, b"a1", true, 0, 0);
        let s = edit_sig(&sk, @0x123, tok, 0, b"x");
        object::transfer(user, obj(tok), @0x456);
        do_edit(buyer, tok, b"x", s);
    }

    // DA SAPERE (riesce): una firma di modifica non usata resta valida fino alla scadenza anche se nel
    // frattempo l'opera è stata venduta e ricomprata senza altre modifiche.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, buyer = @0x456)]
    fun unused_edit_signature_survives_round_trip(fx: &signer, publisher: &signer, user: &signer, buyer: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_with(&sk, user, b"a1", true, 0, 0);
        let s = edit_sig(&sk, @0x123, tok, 0, b"x");
        object::transfer(user, obj(tok), @0x456);
        object::transfer(buyer, obj(tok), @0x123);
        do_edit(user, tok, b"x", s);
        assert!(token::name(obj(tok)) == utf8(b"x"), 0);
    }

    // DA SAPERE (riesce): con un'opera MODIFICABILE il venditore può cambiarla un attimo prima che un
    // compratore accetti/paghi, se ha in mano una firma di modifica valida e il token è ancora nel suo wallet.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    fun editable_artwork_can_change_just_before_sale(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_with(&sk, user, b"a1", true, 0, 0);
        let s = edit_sig(&sk, @0x123, tok, 0, b"swapped");
        do_edit(user, tok, b"swapped", s);               // stessa transazione/blocco della vendita
        object::transfer(user, obj(tok), @0x456);
        assert!(token::name(obj(tok)) == utf8(b"swapped"), 0);
    }

    // =====================================================================
    // D. Firme
    // =====================================================================

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 3, location = maison::studio)]
    fun malleated_signature_rejected(fx: &signer, publisher: &signer, user: &signer) {
        start(fx, publisher);
        studio::set_signer_key(publisher, PY_PUBKEY);
        fund(@0x123, 1000);
        studio::start_work(user, utf8(b"job-1"), 250, 2000, PY_START_MALLEATED);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 0x10002, location = aptos_std::ed25519)]
    fun short_signature_rejected(fx: &signer, publisher: &signer, user: &signer) {
        let _sk = key_setup(fx, publisher);
        studio::start_work(user, utf8(b"job-1"), 0, 2000, x"00");
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 0x10002, location = aptos_std::ed25519)]
    fun empty_signature_rejected(fx: &signer, publisher: &signer, user: &signer) {
        let _sk = key_setup(fx, publisher);
        studio::start_work(user, utf8(b"job-1"), 0, 2000, x"");
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 3, location = maison::studio)]
    fun zero_signature_rejected(fx: &signer, publisher: &signer, user: &signer) {
        let _sk = key_setup(fx, publisher);
        studio::start_work(user, utf8(b"job-1"), 0, 2000,
            x"00000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000");
    }

    // chiavi di ordine piccolo (2 e 8): rifiutate
    #[test(fx = @aptos_framework, publisher = @maison)]
    #[expected_failure(abort_code = 6, location = maison::studio)]
    fun order2_key_rejected(fx: &signer, publisher: &signer) {
        start(fx, publisher);
        studio::set_signer_key(publisher, x"ecffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f");
    }

    #[test(fx = @aptos_framework, publisher = @maison)]
    #[expected_failure(abort_code = 6, location = maison::studio)]
    fun order8_key_rejected(fx: &signer, publisher: &signer) {
        start(fx, publisher);
        studio::set_signer_key(publisher, x"26e8958fc2b227b045c3f489f2ef98f0d5dfac05d3c63339b13802886d53fc05");
    }

    // 33 byte: lunghezza sbagliata
    #[test(fx = @aptos_framework, publisher = @maison)]
    #[expected_failure(abort_code = 0x10001, location = aptos_std::ed25519)]
    fun long_key_rejected(fx: &signer, publisher: &signer) {
        start(fx, publisher);
        studio::set_signer_key(publisher, x"79b5562e8fe654f94078b112e8a98ba7901f853ae695bed7e0e3910bad04966400");
    }

    // Dopo il cambio di chiave le firme vecchie non valgono più.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 3, location = maison::studio)]
    fun key_rotation_revokes_old_signatures(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        let sig = sign(&sk, studio::start_message(CHAIN, @0x123, utf8(b"c"), 0, 2000));
        studio::set_signer_key(publisher, PY_PUBKEY);
        studio::start_work(user, utf8(b"c"), 0, 2000, sig);
    }

    // Incroci fra azioni: stessi campi "compatibili", dominio diverso.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 3, location = maison::studio)]
    fun mint_signature_cannot_start(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        let sig = sign(&sk, studio::mint_message(CANVAS_HASH, CHAIN, @0x123, utf8(b"c"), utf8(b""), utf8(b"n"), utf8(b"d"), utf8(URI),
            false, 0, 0, 2000));
        studio::start_work(user, utf8(b"c"), 0, 2000, sig);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 3, location = maison::studio)]
    fun mint_signature_cannot_edit(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_with(&sk, user, b"a1", true, 0, 0);
        let sig = sign(&sk, studio::mint_message(CANVAS_HASH, CHAIN, @0x123, utf8(b"a2"), utf8(b""), utf8(b"n"), utf8(b"d"), utf8(URI),
            true, 0, 0, 2000));
        studio::edit(user, CANVAS, tok, utf8(b"n"), utf8(b"d"), utf8(URI), 0, 2000, sig);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 3, location = maison::studio)]
    fun edit_signature_cannot_mint(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_with(&sk, user, b"a1", true, 0, 0);
        let sig = edit_sig(&sk, @0x123, tok, 0, b"n");
        studio::mint(user, CANVAS, utf8(b"a2"), utf8(b""), utf8(b"n"), utf8(b"d"), utf8(URI), true, 0, 0, 2000, sig);
    }

    // I tre domini differiscono già nei primi 14 byte e nessuno è prefisso di un altro;
    // spostare byte fra campi vicini cambia i prefissi di lunghezza.
    #[test]
    fun message_framing_is_unambiguous() {
        let s = studio::start_message(CHAIN, @0x1, utf8(b""), 0, 0);
        let m = studio::mint_message(CANVAS_HASH, CHAIN, @0x1, utf8(b""), utf8(b""), utf8(b""), utf8(b""), utf8(b""), false, 0, 0, 0);
        let e = studio::edit_message(CANVAS_HASH, CHAIN, @0x1, @0x2, 0, utf8(b""), utf8(b""), utf8(b""), 0, 0);
        let i = 0; let ds = false; let de = false; let dse = false;
        while (i < 14) {
            if (*vector::borrow(&s, i) != *vector::borrow(&m, i)) ds = true;
            if (*vector::borrow(&e, i) != *vector::borrow(&m, i)) de = true;
            if (*vector::borrow(&s, i) != *vector::borrow(&e, i)) dse = true;
            i = i + 1;
        };
        assert!(ds && de && dse, 0);
        // spostamento di byte fra titolo e descrizione, e fra id e titolo
        assert!(studio::mint_message(CANVAS_HASH, CHAIN, @0x1, utf8(b"i"), utf8(b""), utf8(b"ab"), utf8(b"c"), utf8(b"u"), false, 0, 0, 0)
             != studio::mint_message(CANVAS_HASH, CHAIN, @0x1, utf8(b"i"), utf8(b""), utf8(b"a"), utf8(b"bc"), utf8(b"u"), false, 0, 0, 0), 1);
        assert!(studio::mint_message(CANVAS_HASH, CHAIN, @0x1, utf8(b"ia"), utf8(b""), utf8(b"b"), utf8(b"c"), utf8(b"u"), false, 0, 0, 0)
             != studio::mint_message(CANVAS_HASH, CHAIN, @0x1, utf8(b"i"), utf8(b""), utf8(b"ab"), utf8(b"c"), utf8(b"u"), false, 0, 0, 0), 2);
        // rete e contratto stanno nei byte firmati: rete al byte 14, indirizzo del contratto ai byte 15..46
        assert!(*vector::borrow(&m, 14) == CHAIN, 3);
        assert!(*vector::borrow(&m, 45) == 0xca && *vector::borrow(&m, 46) == 0xfe, 4);
        assert!(studio::mint_message(CANVAS_HASH, 1, @0x1, utf8(b""), utf8(b""), utf8(b""), utf8(b""), utf8(b""), false, 0, 0, 0) != m, 5);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    fun expiry_boundary_is_inclusive(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        mint_full(&sk, user, b"a1", utf8(b"T"), utf8(b"D"), false, 0, 0, 1000);   // adesso = 1000
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 2, location = maison::studio)]
    fun expiry_one_second_late_fails(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        mint_full(&sk, user, b"a1", utf8(b"T"), utf8(b"D"), false, 0, 0, 999);
    }

    // ---------- mint.py e contratto: stessi byte nei casi limite ----------

    #[test]
    fun python_bytes_match_edge_cases() {
        // id vuoto, titolo di 128 byte (32 emoji da 4 byte), descrizione di 2048 byte, indirizzo corto
        // scritto "0X1A", fee e scadenza al massimo u64
        assert!(studio::mint_message(CANVAS_HASH, 4, @0x1a, utf8(b""), utf8(b""), utf8(PY_M1_NAME), repeat(x"c3a8", 1024), utf8(b"x"),
            false, 0, U64_MAX, U64_MAX) == PY_M1, 1);
        assert!(string::length(&utf8(PY_M1_NAME)) == 128, 11);
        // descrizione vuota, titolo di 127 byte, indirizzo pieno, rete 1, scadenza 0
        assert!(studio::mint_message(CANVAS_HASH, 1, @0xabababababababababababababababababababababababababababababababab,
            utf8(b"a"), utf8(b"w-1"), repeat(b"n", 127), utf8(b""), utf8(b"ipfs://x"), true, 1000, 0, 0) == PY_M2, 2);
        // id di 300 byte (lunghezza su 2 byte), contratto scritto "0xCAFE"
        assert!(studio::start_message(2, @0x123, repeat(b"j", 300), 1, U64_MAX) == PY_S1, 3);
        assert!(studio::edit_message(CANVAS_HASH, 4, @0x123, @0xffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff,
            U64_MAX, utf8(x"c3a0"), utf8(b""), utf8(b"u"), U64_MAX, 1) == PY_E1, 4);
    }

    // =====================================================================
    // E. Testi: limiti dello standard
    // =====================================================================

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    fun max_length_texts_mint_ok(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_full(&sk, user, b"a1", utf8(PY_M1_NAME), repeat(x"c3a8", 1024), true, 0, 0, 2000);
        assert!(token::name(obj(tok)) == utf8(PY_M1_NAME), 0);
    }

    // Titolo di 129 byte, anche se firmato: il conio fallisce per intero (e la commissione non viene presa).
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 0x20004, location = aptos_token_objects::token)]
    fun name_129_bytes_fails(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        fund(@0x123, 1000);
        mint_full(&sk, user, b"a1", repeat(b"n", 129), utf8(b"D"), false, 0, 300, 2000);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 0x20006, location = aptos_token_objects::token)]
    fun description_2049_bytes_fails(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        mint_full(&sk, user, b"a1", utf8(b"T"), repeat(b"d", 2049), false, 0, 0, 2000);
    }

    // Modifica con titolo troppo lungo: fallisce per intero, il contatore delle modifiche non avanza.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 0x20004, location = aptos_token_objects::token)]
    fun edit_name_129_bytes_fails(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_with(&sk, user, b"a1", true, 0, 0);
        let name = repeat(b"n", 129);
        let sig = sign(&sk, studio::edit_message(CANVAS_HASH, CHAIN, @0x123, tok, 0, name, utf8(b"d"), utf8(URI), 0, 2000));
        studio::edit(user, CANVAS, tok, name, utf8(b"d"), utf8(URI), 0, 2000, sig);
    }

    // DA SAPERE (riesce): il contratto accetta titolo, descrizione e URI VUOTI se il sito li firma
    // (mint.py li rifiuta). Gli id vuoti invece, dalla versione 2, li rifiuta anche il contratto.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    fun empty_texts_accepted_if_signed(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        let msg = studio::mint_message(CANVAS_HASH, CHAIN, @0x123, utf8(b"a1"), utf8(b""), utf8(b""), utf8(b""), utf8(b""), true, 0, 0, 2000);
        studio::mint(user, CANVAS, utf8(b"a1"), utf8(b""), utf8(b""), utf8(b""), utf8(b""), true, 0, 0, 2000, sign(&sk, msg));
        let tok = *option::borrow(&studio::token_of(utf8(b"a1")));
        assert!(token::name(obj(tok)) == utf8(b"") && token::uri(obj(tok)) == utf8(b""), 0);
    }

    // =====================================================================
    // F. Commissioni
    // =====================================================================

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 0x10004, location = aptos_framework::fungible_asset)]
    fun fee_above_balance_fails(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        fund(@0x123, 100);
        mint_with(&sk, user, b"a1", false, 0, 101);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 0x10004, location = aptos_framework::fungible_asset)]
    fun fee_u64_max_fails(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        fund(@0x123, 100);
        mint_with(&sk, user, b"a1", false, 0, U64_MAX);
    }

    // L'amministratore conia per sé: paga a se stesso, saldo invariato.
    #[test(fx = @aptos_framework, publisher = @maison)]
    fun admin_pays_itself(fx: &signer, publisher: &signer) {
        let sk = key_setup(fx, publisher);
        fund(@maison, 500);
        mint_with(&sk, publisher, b"a1", false, 0, 300);
        assert!(coin::balance<AptosCoin>(@maison) == 500, 0);
    }

    // Amministratore = un OGGETTO (un altro contratto chiama accept_admin col signer dell'oggetto):
    // i pagamenti arrivano comunque, niente si blocca.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    fun admin_can_be_an_object_and_still_gets_paid(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        let cref = object::create_object(@0x777);
        let vault = object::address_from_constructor_ref(&cref);
        studio::offer_admin(publisher, vault);
        studio::accept_admin(&object::generate_signer(&cref));
        fund(@0x123, 1000);
        mint_with(&sk, user, b"a1", false, 0, 300);
        assert!(coin::balance<AptosCoin>(vault) == 300, 0);
    }

    // Amministratore senza risorsa Account, con il flag "default account resource" SPENTO e poi ACCESO.
    #[test(fx = @aptos_framework, publisher = @maison, admin2 = @0x999, user = @0x123)]
    fun admin_without_account_resource_gets_paid_flag_off(fx: &signer, publisher: &signer, admin2: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        features::change_feature_flags_for_testing(fx, vector[], vector[features::get_default_account_resource_feature()]);
        studio::offer_admin(publisher, @0x999);
        studio::accept_admin(admin2);
        assert!(!account::exists_at(@0x999), 0);
        fund(@0x123, 1000);
        mint_with(&sk, user, b"a1", false, 0, 300);
        assert!(coin::balance<AptosCoin>(@0x999) == 300, 1);
    }

    #[test(fx = @aptos_framework, publisher = @maison, admin2 = @0x999, user = @0x123)]
    fun admin_without_account_resource_gets_paid_flag_on(fx: &signer, publisher: &signer, admin2: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        features::change_feature_flags_for_testing(fx, vector[features::get_default_account_resource_feature()], vector[]);
        studio::offer_admin(publisher, @0x999);
        studio::accept_admin(admin2);
        fund(@0x123, 1000);
        mint_with(&sk, user, b"a1", false, 0, 300);
        assert!(coin::balance<AptosCoin>(@0x999) == 300, 1);
    }

    // Pagatore finanziato con la vecchia via "coin" (non fungible asset): la commissione passa lo stesso.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    fun payer_funded_through_legacy_coin_path(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        let (burn_cap, mint_cap) = aptos_coin::initialize_for_test(fx);
        account::create_account_for_test(@0x123);
        coin::register<AptosCoin>(user);
        coin::deposit(@0x123, coin::mint<AptosCoin>(1000, &mint_cap));
        mint_with(&sk, user, b"a1", false, 0, 300);
        assert!(coin::balance<AptosCoin>(@maison) == 300 && coin::balance<AptosCoin>(@0x123) == 700, 0);
        coin::destroy_burn_cap(burn_cap);
        coin::destroy_mint_cap(mint_cap);
    }

    // =====================================================================
    // G. Blocchi e dispetti (dipendono da cosa firma il sito)
    // =====================================================================

    // SOLO SE il sito firma lo stesso id per due wallet: il primo che paga blocca l'altro.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, other = @0x456)]
    #[expected_failure(abort_code = 5, location = maison::studio)]
    fun same_commission_id_signed_for_two_wallets_first_wins(fx: &signer, publisher: &signer, user: &signer, other: &signer) {
        let sk = key_setup(fx, publisher);
        let s1 = sign(&sk, studio::start_message(CHAIN, @0x123, utf8(b"c"), 0, 2000));
        let s2 = sign(&sk, studio::start_message(CHAIN, @0x456, utf8(b"c"), 0, 2000));
        studio::start_work(other, utf8(b"c"), 0, 2000, s2);
        studio::start_work(user, utf8(b"c"), 0, 2000, s1);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, other = @0x456)]
    #[expected_failure(abort_code = 4, location = maison::studio)]
    fun same_artwork_id_signed_for_two_wallets_first_wins(fx: &signer, publisher: &signer, user: &signer, other: &signer) {
        let sk = key_setup(fx, publisher);
        mint_with(&sk, other, b"a1", false, 0, 0);
        mint_with(&sk, user, b"a1", false, 0, 0);
    }

    // Le due tabelle sono separate: lo stesso id come commissione e come opera non si disturbano.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    fun commission_and_artwork_ids_do_not_collide(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        let s = sign(&sk, studio::start_message(CHAIN, @0x123, utf8(b"a1"), 0, 2000));
        studio::start_work(user, utf8(b"a1"), 0, 2000, s);
        mint_with(&sk, user, b"a1", false, 0, 0);
        assert!(option::is_some(&studio::work_paid(utf8(b"a1"))) && option::is_some(&studio::token_of(utf8(b"a1"))), 0);
    }

    // DA SAPERE (riesce): chi ha la chiave del sito conia quante opere vuole, gratis, senza start_work.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    fun signing_key_holder_mints_without_start_and_without_limit(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        mint_with(&sk, user, b"a1", false, 0, 0);
        mint_with(&sk, user, b"a2", false, 0, 0);
        mint_with(&sk, user, b"a3", false, 0, 0);
        assert!(collection::count(coll_obj()) == option::some(3), 0);
        assert!(option::is_none(&studio::work_paid(utf8(b"a1"))), 1);
    }

    // DA SAPERE: un'opera mandata per errore all'indirizzo della Casa è persa per sempre
    // (nemmeno chi pubblica la può riprendere).
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 0x50003, location = aptos_framework::object)]
    fun token_sent_to_house_is_stuck(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_with(&sk, user, b"a1", false, 0, 0);
        object::transfer(user, obj(tok), house());
        object::transfer(publisher, obj(tok), @maison);
    }

    // =====================================================================
    // H. Passaggio dell'amministrazione
    // =====================================================================

    #[test(fx = @aptos_framework, publisher = @maison)]
    fun offer_to_self_cancels_pending_offer(fx: &signer, publisher: &signer) {
        start(fx, publisher);
        studio::offer_admin(publisher, @0x999);
        studio::offer_admin(publisher, @maison);
        studio::accept_admin(publisher);
        assert!(studio::admin() == @maison, 0);
    }

    #[test(fx = @aptos_framework, publisher = @maison, old = @0x999)]
    #[expected_failure(abort_code = 7, location = maison::studio)]
    fun reoffer_invalidates_previous_offer(fx: &signer, publisher: &signer, old: &signer) {
        start(fx, publisher);
        studio::offer_admin(publisher, @0x999);
        studio::offer_admin(publisher, @0x888);
        studio::accept_admin(old);
    }

    #[test(fx = @aptos_framework, publisher = @maison, admin2 = @0x999)]
    #[expected_failure(abort_code = 7, location = maison::studio)]
    fun accept_twice_fails(fx: &signer, publisher: &signer, admin2: &signer) {
        start(fx, publisher);
        studio::offer_admin(publisher, @0x999);
        studio::accept_admin(admin2);
        studio::accept_admin(admin2);
    }

    #[test(fx = @aptos_framework, publisher = @maison, admin2 = @0x999)]
    #[expected_failure(abort_code = 1, location = maison::studio)]
    fun pending_admin_has_no_power_before_accepting(fx: &signer, publisher: &signer, admin2: &signer) {
        start(fx, publisher);
        studio::offer_admin(publisher, @0x999);
        studio::set_signer_key(admin2, PY_PUBKEY);
    }

    #[test(fx = @aptos_framework, publisher = @maison, admin2 = @0x999)]
    #[expected_failure(abort_code = 1, location = maison::studio)]
    fun old_admin_cannot_offer_again(fx: &signer, publisher: &signer, admin2: &signer) {
        start(fx, publisher);
        studio::offer_admin(publisher, @0x999);
        studio::accept_admin(admin2);
        studio::offer_admin(publisher, @maison);
    }

    #[test(fx = @aptos_framework, publisher = @maison, admin2 = @0x999)]
    #[expected_failure(abort_code = 7, location = maison::studio)]
    fun old_admin_cannot_take_back(fx: &signer, publisher: &signer, admin2: &signer) {
        start(fx, publisher);
        studio::offer_admin(publisher, @0x999);
        studio::accept_admin(admin2);
        studio::accept_admin(publisher);
    }

    // Senza offerta in corso nessuno può accettare.
    #[test(fx = @aptos_framework, publisher = @maison)]
    #[expected_failure(abort_code = 7, location = maison::studio)]
    fun accept_without_offer_fails(fx: &signer, publisher: &signer) {
        start(fx, publisher);
        studio::accept_admin(publisher);
    }
}
