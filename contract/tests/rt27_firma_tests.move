// Red team 27 dic 2026, tema "firma": cosa può fare chi ruba una chiave, e un diritto di royalty che non rende nulla.
// Ogni test documenta un comportamento (il contratto è immutabile: qui non si corregge niente, si misura).
#[test_only]
module maison::rt27_firma_tests {
    const CANVAS: vector<u8> = x"0178da1d8b4b0ac0200c05af12720093fe36455df42a22add01f2ac6debeb5f0606098a75359a11efb990c6e39df3391882819d41557ea9999be02a1042fcb550d3230746d68b50bd1ed1edca72704f7fc88064724abdbcfbe93981bde";
    const CANVAS_HASH: vector<u8> = x"8eb0314ecf609db2ffbc79b2a046c287d00c12b68abda825555f71802e1ad1f1";
    const MIN_RIGHT_PRICE: u64 = 10000000;
    const CHAIN: u8 = 4;
    const URI: vector<u8> = b"https://maisonapt.app/m";
    use std::option;
    use std::signer;
    use std::string::{utf8, String};
    use aptos_std::ed25519;
    use aptos_framework::account;
    use aptos_framework::aptos_coin;
    use aptos_framework::aptos_coin::AptosCoin;
    use aptos_framework::chain_id;
    use aptos_framework::coin;
    use aptos_framework::fungible_asset::Metadata;
    use aptos_framework::object::{Self, Object};
    use aptos_framework::primary_fungible_store;
    use aptos_framework::timestamp;
    use maison::studio;

    fun key_setup(fx: &signer, publisher: &signer): ed25519::SecretKey {
        timestamp::set_time_has_started_for_testing(fx);
        timestamp::update_global_time_for_test_secs(1000);
        chain_id::initialize_for_test(fx, CHAIN);
        account::create_account_for_test(signer::address_of(publisher));
        studio::init_for_test(publisher);
        let (sk, pk) = ed25519::generate_keys();
        studio::set_signer_key(publisher, ed25519::validated_public_key_to_bytes(&pk));
        primary_fungible_store::deposit(@0xdead, aptos_coin::mint_apt_fa_for_test(1));
        sk
    }

    fun fund(addr: address, amount: u64) {
        if (!account::exists_at(addr)) { account::create_account_for_test(addr); };
        primary_fungible_store::deposit(addr, aptos_coin::mint_apt_fa_for_test(amount));
    }

    fun bal(addr: address): u64 { coin::balance<AptosCoin>(addr) }
    fun apt(): Object<Metadata> { object::address_to_object<Metadata>(@0xa) }
    fun s(b: vector<u8>): String { utf8(b) }

    fun sign(sk: &ed25519::SecretKey, msg: vector<u8>): vector<u8> {
        ed25519::signature_to_bytes(&ed25519::sign_arbitrary_bytes(sk, msg))
    }

    fun mint_c(sk: &ed25519::SecretKey, user: &signer, id: vector<u8>, royalty_bps: u64): address {
        let who = signer::address_of(user);
        let sig = sign(sk, studio::mint_message(CANVAS_HASH, CHAIN, who, utf8(id), utf8(b""), utf8(b"Title"),
            utf8(b"Desc"), utf8(URI), false, royalty_bps, 0, 2000));
        studio::mint(user, CANVAS, utf8(id), utf8(b""), utf8(b"Title"), utf8(b"Desc"), utf8(URI),
            false, royalty_bps, 0, 2000, sig);
        *option::borrow(&studio::token_of(utf8(id)))
    }

    // F4 (basso, da conoscere): un diritto di royalty con quota del creatore 0% si mette in vendita e si compra come
    // gli altri. Chi compra paga il prezzo e poi non riceve mai niente: tutto il cassetto va alla Maison.
    #[test(fx = @aptos_framework, publisher = @maison, seller = @0x123, victim = @0x456)]
    fun zero_bps_right_is_sold_and_earns_nothing(fx: &signer, publisher: &signer, seller: &signer, victim: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, seller, b"z1", 0);
        studio::list_right(seller, s(b"z1"), 50 * MIN_RIGHT_PRICE);           // 5 APT per un diritto che vale 0
        fund(@0x456, 50 * MIN_RIGHT_PRICE);
        studio::buy_right(victim, s(b"z1"), 50 * MIN_RIGHT_PRICE);
        assert!(bal(@0x456) == 0, 0);                                           // la vittima ha pagato tutto
        primary_fungible_store::deposit(studio::drawer_of(s(b"z1")), aptos_coin::mint_apt_fa_for_test(1000000));
        let (to_holder, to_maison) = studio::royalty_due(s(b"z1"));
        assert!(to_holder == 0 && to_maison == 1000000, 1);                     // e non riceverà mai niente
    }

    // Chiave del sito rubata: una firma con una cifra enorme fa pagare SOLO all'amministratore, mai al ladro.
    // (Il ladro non guadagna; ma un sito alterato che prepara la stessa firma svuota il wallet della vittima verso
    // l'amministratore: il contratto non ha un tetto alla commissione.)
    #[test(fx = @aptos_framework, publisher = @maison, victim = @0x123)]
    fun stolen_site_key_fee_goes_only_to_admin(fx: &signer, publisher: &signer, victim: &signer) {
        let sk = key_setup(fx, publisher);
        fund(@0x123, 1_000_000_000);
        let msg = studio::start_message(CHAIN, @0x123, s(b"w-huge"), 1_000_000_000, 2000);
        studio::start_work(victim, s(b"w-huge"), 1_000_000_000, 2000, sign(&sk, msg));
        assert!(bal(@0x123) == 0 && bal(@maison) == 1_000_000_000, 0);       // nessun tetto: tutto all'amministratore
    }

    // Il guardiano (anche se rubato) può solo mettere in pausa: con la pausa una chiave del sito rubata non conia più.
    #[test(fx = @aptos_framework, publisher = @maison, guardian = @0x777, thief = @0x456)]
    #[expected_failure(abort_code = 17, location = maison::studio)]
    fun guardian_pause_stops_stolen_site_key(fx: &signer, publisher: &signer, guardian: &signer, thief: &signer) {
        let sk = key_setup(fx, publisher);
        studio::set_guardian(publisher, @0x777);
        studio::pause(guardian);
        mint_c(&sk, thief, b"squat", 1000);
    }

    // Il guardiano non può togliere la pausa né toccare il diritto di nessuno.
    #[test(fx = @aptos_framework, publisher = @maison, guardian = @0x777)]
    #[expected_failure(abort_code = 1, location = maison::studio)]
    fun guardian_cannot_unpause(fx: &signer, publisher: &signer, guardian: &signer) {
        key_setup(fx, publisher);
        studio::set_guardian(publisher, @0x777);
        studio::pause(guardian);
        studio::set_paused(guardian, false);
    }

    // L'amministratore non diventa titolare del diritto di un altro e non ritira la sua parte.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 23, location = maison::studio)]
    fun admin_cannot_take_holder_share(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", 1000);
        primary_fungible_store::deposit(studio::drawer_of(s(b"a1")), aptos_coin::mint_apt_fa_for_test(1000));
        studio::withdraw_royalties(publisher, s(b"a1"), apt());
    }
}
