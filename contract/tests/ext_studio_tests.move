// Outside review, 30 December 2026. Properties the existing suite does not assert.
#[test_only]
module maison::ext_studio_tests {
    use std::option;
    use std::signer;
    use std::string::utf8;
    use aptos_std::ed25519;
    use aptos_framework::account;
    use aptos_framework::aptos_coin;
    use aptos_framework::chain_id;
    use aptos_framework::object::{Self, Object};
    use aptos_framework::primary_fungible_store;
    use aptos_framework::timestamp;
    use aptos_token_objects::token::{Self, Token};
    use maison::studio;

    const CANVAS: vector<u8> = x"0178da1d8b4b0ac0200c05af12720093fe36455df42a22add01f2ac6debeb5f0606098a75359a11efb990c6e39df3391882819d41557ea9999be02a1042fcb550d3230746d68b50bd1ed1edca72704f7fc88064724abdbcfbe93981bde";
    const CANVAS_HASH: vector<u8> = x"8eb0314ecf609db2ffbc79b2a046c287d00c12b68abda825555f71802e1ad1f1";
    const EMPTY_HASH: vector<u8> = x"a7ffc6f8bf1ed76651c14756a061d662f580ff4de43b49fa82d80a4b80f8434a";
    const CHAIN: u8 = 4;

    fun setup(): ed25519::SecretKey {
        let fx = account::create_signer_for_test(@aptos_framework);
        timestamp::set_time_has_started_for_testing(&fx);
        timestamp::update_global_time_for_test_secs(1000);
        chain_id::initialize_for_test(&fx, CHAIN);
        let p = account::create_account_for_test(@maison);
        studio::init_for_test(&p);
        let (sk, pk) = ed25519::generate_keys();
        studio::set_signer_key(&p, ed25519::validated_public_key_to_bytes(&pk));
        primary_fungible_store::deposit(@0xdead, aptos_coin::mint_apt_fa_for_test(1));
        sk
    }

    fun user(a: address): signer { account::create_signer_for_test(a) }

    fun mint(sk: &ed25519::SecretKey, who: &signer, id: vector<u8>, editable: bool, bps: u64): Object<Token> {
        let m = studio::mint_message(CANVAS_HASH, CHAIN, signer::address_of(who), utf8(id), utf8(b""), utf8(b"T"),
            utf8(b"D"), utf8(b"https://maisonapt.app/m"), editable, bps, 0, 2000);
        studio::mint(who, CANVAS, utf8(id), utf8(b""), utf8(b"T"), utf8(b"D"), utf8(b"https://maisonapt.app/m"),
            editable, bps, 0, 2000, ed25519::signature_to_bytes(&ed25519::sign_arbitrary_bytes(sk, m)));
        object::address_to_object<Token>(*option::borrow(&studio::token_of(utf8(id))))
    }

    // Uniqueness is NOT a rule of the contract: the site key can sign the same drawing under two ids.
    #[test]
    fun ext_same_drawing_can_be_minted_twice() {
        let sk = setup();
        let a = mint(&sk, &user(@0x1A), b"one", false, 0);
        let b = mint(&sk, &user(@0x1B), b"two", false, 0);
        assert!(a != b, 0);
        assert!(studio::canvas_of(object::object_address(&a)) == studio::canvas_of(object::object_address(&b)), 1);
        // and a burned drawing comes back under a new id: only the ID is spent forever
        studio::burn(&user(@0x1A), object::object_address(&a));
        let c = mint(&sk, &user(@0x1A), b"three", false, 0);
        assert!(studio::canvas_of(object::object_address(&c)) == CANVAS, 2);
    }

    // An edit writes name, description AND uri.
    #[test]
    fun ext_edit_writes_all_three_texts() {
        let sk = setup();
        let who = user(@0x1A);
        let t = mint(&sk, &who, b"one", true, 0);
        let ta = object::object_address(&t);
        let m = studio::edit_message(EMPTY_HASH, CHAIN, @0x1A, ta, 0, utf8(b"N2"), utf8(b"D2"), utf8(b"https://u2"), 0, 2000);
        studio::edit(&who, vector[], ta, utf8(b"N2"), utf8(b"D2"), utf8(b"https://u2"), 0, 2000,
            ed25519::signature_to_bytes(&ed25519::sign_arbitrary_bytes(&sk, m)));
        assert!(token::name(t) == utf8(b"N2") && token::description(t) == utf8(b"D2") && token::uri(t) == utf8(b"https://u2"), 0);
    }

    // No reservation may survive without a listing (unlist, sale, burn, public relist).
    #[test]
    fun ext_no_reservation_without_a_listing() {
        let sk = setup();
        let alice = user(@0x1A);
        let bob = user(@0x1B);
        let t = mint(&sk, &alice, b"one", false, 1000);
        studio::list_right_to(&alice, utf8(b"one"), 10000000, @0x1B);
        studio::unlist_right(&alice, utf8(b"one"));
        assert!(option::is_none(&studio::right_reserved_for(utf8(b"one"))), 0);
        studio::list_right_to(&alice, utf8(b"one"), 10000000, @0x1B);
        studio::list_right(&alice, utf8(b"one"), 10000000);
        assert!(option::is_none(&studio::right_reserved_for(utf8(b"one"))), 1);
        studio::list_right_to(&alice, utf8(b"one"), 10000000, @0x1B);
        primary_fungible_store::deposit(@0x1B, aptos_coin::mint_apt_fa_for_test(20000000));
        studio::buy_right(&bob, utf8(b"one"), 10000000);
        assert!(option::is_none(&studio::right_reserved_for(utf8(b"one"))) && option::is_none(&studio::right_listing(utf8(b"one"))), 2);
        studio::list_right_to(&bob, utf8(b"one"), 10000000, @0x1A);
        object::transfer(&alice, t, @0x1B);
        studio::burn(&bob, object::object_address(&t));
        assert!(option::is_none(&studio::right_reserved_for(utf8(b"one"))) && option::is_none(&studio::right_listing(utf8(b"one"))), 3);
    }

    // Both ways of listing obey the same ceiling.
    #[test]
    #[expected_failure(abort_code = 26, location = maison::studio)]
    fun ext_reserved_price_ceiling() {
        let sk = setup();
        let alice = user(@0x1A);
        mint(&sk, &alice, b"one", false, 1000);
        studio::list_right_to(&alice, utf8(b"one"), 1000000000000001, @0x1B);
    }

    // The seller lowered the price: a buyer still holding the old, HIGHER price must be stopped, not overcharged.
    #[test]
    #[expected_failure(abort_code = 25, location = maison::studio)]
    fun ext_price_lowered_under_the_buyer_aborts() {
        let sk = setup();
        let alice = user(@0x1A);
        mint(&sk, &alice, b"one", false, 1000);
        primary_fungible_store::deposit(@0x1B, aptos_coin::mint_apt_fa_for_test(90000000));
        studio::list_right(&alice, utf8(b"one"), 80000000);
        studio::list_right(&alice, utf8(b"one"), 10000000);
        studio::buy_right(&user(@0x1B), utf8(b"one"), 80000000);
    }

    // A drawing made of the format byte alone is not a drawing.
    #[test]
    #[expected_failure(abort_code = 22, location = maison::studio)]
    fun ext_format_byte_alone_is_refused() {
        let sk = setup();
        let who = user(@0x1A);
        let m = studio::mint_message(std::hash::sha3_256(x"01"), CHAIN, @0x1A, utf8(b"one"), utf8(b""), utf8(b"T"),
            utf8(b"D"), utf8(b"u"), false, 0, 0, 2000);
        studio::mint(&who, x"01", utf8(b"one"), utf8(b""), utf8(b"T"), utf8(b"D"), utf8(b"u"), false, 0, 0, 2000,
            ed25519::signature_to_bytes(&ed25519::sign_arbitrary_bytes(&sk, m)));
    }
}
