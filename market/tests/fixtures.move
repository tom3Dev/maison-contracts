// Attrezzi comuni ai test del mercato: orologio, APT, e opere VERE coniate da maison::studio
// (con la firma del sito, come in produzione), più un token estraneo per provare che non entra.
#[test_only]
module maison_market::fixtures {

    // Disegno di prova (mint.TEST_CANVAS = 0x01 + zlib(SVG)) e il suo sha3-256.
    const CANVAS: vector<u8> = x"0178da1d8b4b0ac0200c05af12720093fe36455df42a22add01f2ac6debeb5f0606098a75359a11efb990c6e39df3391882819d41557ea9999be02a1042fcb550d3230746d68b50bd1ed1edca72704f7fc88064724abdbcfbe93981bde";
    const CANVAS_HASH: vector<u8> = x"8eb0314ecf609db2ffbc79b2a046c287d00c12b68abda825555f71802e1ad1f1";
    use std::option;
    use std::string::utf8;
    use aptos_std::ed25519;
    use aptos_framework::account;
    use aptos_framework::aptos_coin::{Self, AptosCoin};
    use aptos_framework::chain_id;
    use aptos_framework::coin;
    use aptos_framework::fungible_asset::Metadata;
    use aptos_framework::object::{Self, Object};
    use aptos_framework::primary_fungible_store;
    use aptos_framework::timestamp;
    use aptos_token_objects::collection;
    use aptos_token_objects::royalty;
    use aptos_token_objects::token::{Self, Token};
    use maison::studio;
    use maison_market::house;

    const T0: u64 = 1000;
    const CHAIN: u8 = 4;
    const FEE: address = @0xFEE;
    const NEVER: u64 = 18446744073709551615;    // scadenza delle firme di conio nei test

    public fun sig(a: address): signer { account::create_signer_for_test(a) }

    /// Orologio a 1000, studio e mercato inizializzati (commissione della Casa: quella iniziale, 1%).
    public fun start() {
        let fx = sig(@aptos_framework);
        timestamp::set_time_has_started_for_testing(&fx);
        timestamp::update_global_time_for_test_secs(T0);
        chain_id::initialize_for_test(&fx, CHAIN);
        account::create_account_for_test(@maison);
        studio::init_for_test(&sig(@maison));
        house::init_for_test(&sig(@maison_market));
    }

    /// Come start, con commissione della Casa `bps` incassata da 0xFEE.
    public fun start_with_fee(bps: u64) {
        start();
        house::set_fee(&sig(@maison_market), bps);
        house::set_fee_address(&sig(@maison_market), FEE);
    }

    public fun at(secs: u64) { timestamp::update_global_time_for_test_secs(secs) }

    public fun fund(addr: address, amount: u64) {
        primary_fungible_store::deposit(addr, aptos_coin::mint_apt_fa_for_test(amount));
    }

    public fun bal(addr: address): u64 { coin::balance<AptosCoin>(addr) }

    public fun apt(): Object<Metadata> { object::address_to_object<Metadata>(@0xa) }

    /// Conia un'opera vera con studio::mint, firmata dal sito, per `to`. La royalty del token è
    /// 2,5% della Maison + `creator_bps` del creatore, pagata al cassetto dell'opera.
    /// (Ogni conio usa una chiave del sito nuova: nei test non serve conservarla.)
    public fun mint(id: vector<u8>, to: address, creator_bps: u64): Object<Token> {
        let (sk, pk) = ed25519::generate_keys();
        studio::set_signer_key(&sig(@maison), ed25519::validated_public_key_to_bytes(&pk));
        let msg = studio::mint_message(CANVAS_HASH, CHAIN, to, utf8(id), utf8(b""), utf8(b"Title"), utf8(b"Desc"),
            utf8(b"https://maisonapt.app/m"), false, creator_bps, 0, NEVER);
        let signature = ed25519::signature_to_bytes(&ed25519::sign_arbitrary_bytes(&sk, msg));
        studio::mint(&sig(to), CANVAS, utf8(id), utf8(b""), utf8(b"Title"), utf8(b"Desc"),
            utf8(b"https://maisonapt.app/m"), false, creator_bps, 0, NEVER, signature);
        let t = object::address_to_object<Token>(*option::borrow(&studio::token_of(utf8(id))));
        assert!(studio::is_artwork(object::object_address(&t)), 999);
        t
    }

    /// Il cassetto delle royalty di un'opera (beneficiario della royalty del token).
    public fun drawer(id: vector<u8>): address { studio::drawer_of(utf8(id)) }

    /// Un token qualsiasi di un'altra collezione (stesso nome, altra mano), con una royalty:
    /// NON è un'opera Maison.apt.
    public fun foreign_token(to: address): Object<Token> {
        let creator = sig(@0xBAD);
        collection::create_unlimited_collection(&creator, utf8(b"x"), utf8(b"Maison.apt"), option::none(), utf8(b"https://evil.example"));
        let cref = token::create(&creator, utf8(b"Maison.apt"), utf8(b"d"), utf8(b"Fake"),
            option::some(royalty::create(500, 10000, @0xBAD)), utf8(b"https://evil.example/1"));
        let t = object::object_from_constructor_ref<Token>(&cref);
        object::transfer(&creator, t, to);
        t
    }

    public fun owner_of(t: Object<Token>): address { object::owner(t) }
}
