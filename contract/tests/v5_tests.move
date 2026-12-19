// Versione 5: diritto di royalty con titolare, conti cumulativi, vendita e regalo del diritto, soffitta.
// Ogni test o mostra che la cosa funziona, o dimostra un attacco fallito
// (expected_failure con codice e modulo precisi), o documenta un comportamento da conoscere.
#[test_only]
module maison::v5_tests {

    // Disegno di prova (mint.TEST_CANVAS = 0x01 + zlib(SVG)) e il suo sha3-256.
    const CANVAS: vector<u8> = x"0178da1d8b4b0ac0200c05af12720093fe36455df42a22add01f2ac6debeb5f0606098a75359a11efb990c6e39df3391882819d41557ea9999be02a1042fcb550d3230746d68b50bd1ed1edca72704f7fc88064724abdbcfbe93981bde";
    const CANVAS_HASH: vector<u8> = x"8eb0314ecf609db2ffbc79b2a046c287d00c12b68abda825555f71802e1ad1f1";
    const NOBODY: address = @0xffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff;
    const MIN_RIGHT_PRICE: u64 = 10000000;
    const MAX_RIGHT_PRICE: u64 = 1000000000000000;
    use std::option;
    use std::signer;
    use std::string::{utf8, String};
    use std::vector;
    use aptos_std::ed25519;
    use aptos_framework::account;
    use aptos_framework::aptos_coin;
    use aptos_framework::aptos_coin::AptosCoin;
    use aptos_framework::chain_id;
    use aptos_framework::coin;
    use aptos_framework::event;
    use aptos_framework::fungible_asset::Metadata;
    use aptos_framework::object::{Self, Object, ObjectCore};
    use aptos_framework::primary_fungible_store;
    use aptos_framework::timestamp;
    use aptos_token_objects::collection;
    use aptos_token_objects::token::{Self, Token};
    use maison::studio;

    const CHAIN: u8 = 4;
    const URI: vector<u8> = b"https://maisonapt.app/m";

    // ---------- preparazione (come in v2_tests) ----------

    fun key_setup(fx: &signer, publisher: &signer): ed25519::SecretKey {
        timestamp::set_time_has_started_for_testing(fx);
        timestamp::update_global_time_for_test_secs(1000);
        chain_id::initialize_for_test(fx, CHAIN);
        account::create_account_for_test(signer::address_of(publisher));
        studio::init_for_test(publisher);
        let (sk, pk) = ed25519::generate_keys();
        studio::set_signer_key(publisher, ed25519::validated_public_key_to_bytes(&pk));
        // Sulla catena APT come fungible asset esiste sempre; nei test nasce col primo conio di APT.
        primary_fungible_store::deposit(@0xdead, aptos_coin::mint_apt_fa_for_test(1));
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

    fun mint_c(sk: &ed25519::SecretKey, user: &signer, id: vector<u8>, royalty_bps: u64): address {
        let who = signer::address_of(user);
        let sig = sign(sk, studio::mint_message(CANVAS_HASH, CHAIN, who, utf8(id), utf8(b""), utf8(b"Title"),
            utf8(b"Desc"), utf8(URI), false, royalty_bps, 0, 2000));
        studio::mint(user, CANVAS, utf8(id), utf8(b""), utf8(b"Title"), utf8(b"Desc"), utf8(URI),
            false, royalty_bps, 0, 2000, sig);
        *option::borrow(&studio::token_of(utf8(id)))
    }

    fun handover(publisher: &signer, admin2: &signer) {
        let who = signer::address_of(admin2);
        if (!account::exists_at(who)) { account::create_account_for_test(who); };
        studio::offer_admin(publisher, who);
        studio::accept_admin(admin2);
    }

    fun s(b: vector<u8>): String { utf8(b) }

    fun holder_of(id: vector<u8>): address {
        let (_, _, _, _, h) = studio::royalty_info(s(id));
        h
    }

    fun due(id: vector<u8>): (u64, u64) { studio::royalty_due(s(id)) }

    // Le due parti di quanto spetta sommano sempre al saldo del cassetto, e i conti tornano:
    // usciti + saldo = tutto quello che è arrivato.
    fun check_books(id: vector<u8>, deposits: u64) {
        let drawer = studio::drawer_of(s(id));
        let (h, m) = due(id);
        assert!(h + m == bal(drawer), 900);
        let (tm, th) = studio::royalty_taken(s(id));
        assert!(tm + th + (bal(drawer) as u128) == (deposits as u128), 901);
    }

    // Generatore pseudo-casuale per i test "a proprietà" (sempre lo stesso, test ripetibili).
    fun next(x: u64): u64 { (x * 1103515245 + 12345) % 2147483648 }

    // =====================================================================
    // A. Chi ritira
    // =====================================================================

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    fun holder_withdraws_and_maison_share_goes_too(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", 500);                        // 250 : 500
        assert!(holder_of(b"a1") == @0x123, 0);
        let drawer = studio::drawer_of(s(b"a1"));
        pay(drawer, 7500);
        let (h, m) = due(b"a1");
        assert!(h == 5000 && m == 2500, 1);
        studio::withdraw_royalties(user, s(b"a1"), apt());
        assert!(bal(@maison) == 2500 && bal(@0x123) == 5000 && bal(drawer) == 0, 2);
        assert!(event::was_event_emitted(&studio::royalty_withdrawn_event(
            s(b"a1"), @0xa, @maison, 2500, @0x123, 5000, @0x123)), 3);
        let (h, m) = due(b"a1");
        assert!(h == 0 && m == 0, 4);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, stranger = @0x456)]
    #[expected_failure(abort_code = 23, location = maison::studio)]
    fun stranger_cannot_withdraw(fx: &signer, publisher: &signer, user: &signer, stranger: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", 500);
        pay(studio::drawer_of(s(b"a1")), 1000);
        studio::withdraw_royalties(stranger, s(b"a1"), apt());
    }

    // L'amministratore NON usa withdraw_royalties (non è il titolare): per la sua quota ha l'altra funzione.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 23, location = maison::studio)]
    fun admin_cannot_withdraw_as_holder(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", 500);
        pay(studio::drawer_of(s(b"a1")), 1000);
        studio::withdraw_royalties(publisher, s(b"a1"), apt());
    }

    // Chi compra il TOKEN non diventa titolare del diritto: sono due cose separate.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, buyer = @0x456)]
    #[expected_failure(abort_code = 23, location = maison::studio)]
    fun token_owner_is_not_the_holder(fx: &signer, publisher: &signer, user: &signer, buyer: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_c(&sk, user, b"a1", 500);
        object::transfer(user, object::address_to_object<Token>(tok), @0x456);
        assert!(holder_of(b"a1") == @0x123, 0);
        pay(studio::drawer_of(s(b"a1")), 1000);
        studio::withdraw_royalties(buyer, s(b"a1"), apt());
    }

    // Il titolare ritira anche con un cassetto che spetta tutto alla Maison (creatore 0%).
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    fun holder_with_zero_bps_sends_maison_share(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", 0);
        pay(studio::drawer_of(s(b"a1")), 999);
        studio::withdraw_royalties(user, s(b"a1"), apt());
        assert!(bal(@maison) == 999 && bal(@0x123) == 0, 0);
        assert!(event::was_event_emitted(&studio::royalty_withdrawn_event(
            s(b"a1"), @0xa, @maison, 999, @0x123, 0, @0x123)), 1);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    fun admin_withdraws_maison_share_alone(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", 250);                        // metà e metà
        let drawer = studio::drawer_of(s(b"a1"));
        pay(drawer, 1001);
        studio::withdraw_maison_royalties(publisher, s(b"a1"));
        // la Maison prende per difetto: 500; il titolare ha 501 (l'arrotondamento è suo)
        assert!(bal(@maison) == 500 && bal(drawer) == 501, 0);
        assert!(event::was_event_emitted(&studio::royalty_withdrawn_event(
            s(b"a1"), @0xa, @maison, 500, @0x123, 0, @maison)), 1);
        let (h, m) = due(b"a1");
        assert!(h == 501 && m == 0, 2);
        studio::withdraw_royalties(user, s(b"a1"), apt());
        assert!(bal(@maison) == 500 && bal(@0x123) == 501 && bal(drawer) == 0, 3);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 18, location = maison::studio)]
    fun admin_second_withdraw_finds_nothing(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", 250);
        pay(studio::drawer_of(s(b"a1")), 1000);
        studio::withdraw_maison_royalties(publisher, s(b"a1"));
        studio::withdraw_maison_royalties(publisher, s(b"a1"));   // c'è solo la parte del titolare
    }

    // Dopo il ritiro del titolare il cassetto è vuoto: niente per la Maison.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 18, location = maison::studio)]
    fun admin_finds_nothing_after_holder(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", 250);
        pay(studio::drawer_of(s(b"a1")), 1000);
        studio::withdraw_royalties(user, s(b"a1"), apt());
        studio::withdraw_maison_royalties(publisher, s(b"a1"));
    }

    // Un solo octa con quote 250:1000: la Maison per difetto prende 0, quindi non c'è niente per lei.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 18, location = maison::studio)]
    fun admin_dust_is_nothing(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", 1000);
        pay(studio::drawer_of(s(b"a1")), 4);
        studio::withdraw_maison_royalties(publisher, s(b"a1"));
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, stranger = @0x456)]
    #[expected_failure(abort_code = 1, location = maison::studio)]
    fun stranger_cannot_withdraw_maison_share(fx: &signer, publisher: &signer, user: &signer, stranger: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", 250);
        pay(studio::drawer_of(s(b"a1")), 1000);
        studio::withdraw_maison_royalties(stranger, s(b"a1"));
    }

    // Il titolare di un'opera NON è amministratore: non ritira la quota della Maison da solo.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 1, location = maison::studio)]
    fun holder_cannot_withdraw_maison_share_alone(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", 250);
        pay(studio::drawer_of(s(b"a1")), 1000);
        studio::withdraw_maison_royalties(user, s(b"a1"));
    }

    // Dopo il passaggio di consegne l'ex amministratore non ritira più niente.
    #[test(fx = @aptos_framework, publisher = @maison, admin2 = @0x789, user = @0x123)]
    #[expected_failure(abort_code = 1, location = maison::studio)]
    fun old_admin_cannot_withdraw_maison_share(fx: &signer, publisher: &signer, admin2: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", 250);
        pay(studio::drawer_of(s(b"a1")), 1000);
        handover(publisher, admin2);
        studio::withdraw_maison_royalties(publisher, s(b"a1"));
    }

    // La quota Maison maturata prima del passaggio va all'amministratore del momento del ritiro.
    #[test(fx = @aptos_framework, publisher = @maison, admin2 = @0x789, user = @0x123)]
    fun maison_share_goes_to_admin_at_withdraw_time(fx: &signer, publisher: &signer, admin2: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", 250);
        pay(studio::drawer_of(s(b"a1")), 1000);
        handover(publisher, admin2);
        studio::withdraw_maison_royalties(admin2, s(b"a1"));
        assert!(bal(@0x789) == 500 && bal(@maison) == 0, 0);
    }

    // Se l'amministratore è anche titolare (opera coniata da lui) ritira tutto in un colpo.
    #[test(fx = @aptos_framework, publisher = @maison)]
    fun admin_as_holder_gets_both(fx: &signer, publisher: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, publisher, b"a1", 750);
        pay(studio::drawer_of(s(b"a1")), 1000);
        studio::withdraw_royalties(publisher, s(b"a1"), apt());
        assert!(bal(@maison) == 1000, 0);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 11, location = maison::studio)]
    fun maison_withdraw_for_unminted_fails(fx: &signer, publisher: &signer, user: &signer) {
        let _sk = key_setup(fx, publisher);
        let _ = user;
        pay(studio::drawer_of(s(b"ghost")), 400);
        studio::withdraw_maison_royalties(publisher, s(b"ghost"));
    }

    #[test(fx = @aptos_framework, publisher = @maison)]
    #[expected_failure(abort_code = 11, location = maison::studio)]
    fun royalty_due_of_unminted_fails(fx: &signer, publisher: &signer) {
        let _sk = key_setup(fx, publisher);
        studio::royalty_due(s(b"nope"));
    }

    #[test(fx = @aptos_framework, publisher = @maison)]
    #[expected_failure(abort_code = 11, location = maison::studio)]
    fun right_listing_of_unminted_fails(fx: &signer, publisher: &signer) {
        let _sk = key_setup(fx, publisher);
        studio::right_listing(s(b"nope"));
    }

    // =====================================================================
    // B. Conti cumulativi: nessun octa creato o perso, in qualunque ordine
    // =====================================================================

    // Arrotondamento come nella versione 4 per un ritiro solo: al titolare.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    fun rounding_goes_to_holder(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", 1000);                       // un quinto alla Maison
        let drawer = studio::drawer_of(s(b"a1"));
        pay(drawer, 7);
        studio::withdraw_royalties(user, s(b"a1"), apt());
        assert!(bal(@maison) == 1 && bal(@0x123) == 6, 0);
        // tre octa in più: il totale è 10, alla Maison ne spettano 2 in tutto -> 1 adesso
        pay(drawer, 3);
        studio::withdraw_maison_royalties(publisher, s(b"a1"));
        assert!(bal(@maison) == 2 && bal(drawer) == 2, 1);
        studio::withdraw_royalties(user, s(b"a1"), apt());
        assert!(bal(@maison) == 2 && bal(@0x123) == 8 && bal(drawer) == 0, 2);
    }

    // Un ritiro della Maison a metà non toglie niente al titolare (e viceversa).
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    fun interleaved_withdrawals_are_fair(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", 500);                        // un terzo alla Maison
        let drawer = studio::drawer_of(s(b"a1"));
        pay(drawer, 300);
        studio::withdraw_maison_royalties(publisher, s(b"a1"));           // 100
        pay(drawer, 300);
        studio::withdraw_royalties(user, s(b"a1"), apt());                // 400 al titolare, 100 Maison
        pay(drawer, 3);
        studio::withdraw_maison_royalties(publisher, s(b"a1"));           // totale 603 -> 201: 1
        assert!(bal(@maison) == 201 && bal(@0x123) == 400 && bal(drawer) == 2, 0);
        check_books(b"a1", 603);
    }

    // Prova "a proprietà": versamenti e ritiri di entrambi in ordine casuale, con quote diverse.
    // A ogni passo: niente creato né perso, nessuna parte mai pagata oltre il dovuto; alla fine,
    // a cassetto vuoto, ciascuno ha ESATTAMENTE la sua quota del totale (arrotondamento al titolare).
    fun solo_run(sk: &ed25519::SecretKey, publisher: &signer, user: &signer, id: vector<u8>, bps: u64, seed: u64,
                 steps: u64) {
        let who = signer::address_of(user);
        mint_c(sk, user, id, bps);
        let drawer = studio::drawer_of(s(id));
        let m0 = bal(@maison);
        let dep = 0u64;
        let x = seed;
        let i = 0;
        while (i < steps) {
            x = next(x);
            let op = x % 5;
            if (op == 0) { let a = x % 7 + 1; pay(drawer, a); dep = dep + a; }
            else if (op == 1) { let a = x % 100000 + 1; pay(drawer, a); dep = dep + a; }
            else if (op == 2) {
                if (bal(drawer) > 0) studio::withdraw_royalties(user, s(id), apt());
            } else {
                let (_, m) = due(id);
                if (m > 0) studio::withdraw_maison_royalties(publisher, s(id));
            };
            let to_m = bal(@maison) - m0;
            assert!(to_m + bal(who) + bal(drawer) == dep, 100);
            let maison_cap = (((dep as u128) * 250 / ((250 + bps) as u128)) as u64);
            assert!(to_m <= maison_cap, 101);
            assert!(bal(who) <= dep - maison_cap, 102);
            check_books(id, dep);
            i = i + 1;
        };
        if (bal(drawer) > 0) studio::withdraw_royalties(user, s(id), apt());
        let maison_all = (((dep as u128) * 250 / ((250 + bps) as u128)) as u64);
        assert!(bal(@maison) - m0 == maison_all, 103);
        assert!(bal(who) == dep - maison_all, 104);
        assert!(bal(drawer) == 0, 105);
    }

    #[test(fx = @aptos_framework, publisher = @maison, u1 = @0x101, u2 = @0x102, u3 = @0x103)]
    fun property_solo_bps_0_1_333(fx: &signer, publisher: &signer, u1: &signer, u2: &signer, u3: &signer) {
        let sk = key_setup(fx, publisher);
        solo_run(&sk, publisher, u1, b"p0", 0, 7, 60);
        solo_run(&sk, publisher, u2, b"p1", 1, 11, 60);
        solo_run(&sk, publisher, u3, b"p333", 333, 13, 60);
    }

    #[test(fx = @aptos_framework, publisher = @maison, u1 = @0x104, u2 = @0x105, u3 = @0x106)]
    fun property_solo_bps_250_750_1000(fx: &signer, publisher: &signer, u1: &signer, u2: &signer, u3: &signer) {
        let sk = key_setup(fx, publisher);
        solo_run(&sk, publisher, u1, b"p250", 250, 17, 60);
        solo_run(&sk, publisher, u2, b"p750", 750, 19, 60);
        solo_run(&sk, publisher, u3, b"p1000", 1000, 23, 60);
    }

    #[test(fx = @aptos_framework, publisher = @maison, u1 = @0x107, u2 = @0x108, u3 = @0x109)]
    fun property_solo_other_seeds(fx: &signer, publisher: &signer, u1: &signer, u2: &signer, u3: &signer) {
        let sk = key_setup(fx, publisher);
        solo_run(&sk, publisher, u1, b"q1", 999, 29, 80);
        solo_run(&sk, publisher, u2, b"q2", 7, 31, 80);
        solo_run(&sk, publisher, u3, b"q3", 500, 37, 80);
    }

    // Con titolari che cambiano (regali e vendite), un passaggio di amministrazione a metà, e ritiri di
    // tutti in ordine casuale: APT mai creati né persi fra tutti i conti, conti del cassetto sempre
    // in pari, e alla fine la Maison (vecchio + nuovo amministratore) ha esattamente la sua quota
    // del totale delle royalty più l'1% di ogni vendita.
    fun pick(i: u64, a: &signer, b: &signer, c: &signer): &signer {
        if (i == 0) a else if (i == 1) b else c
    }

    #[test(fx = @aptos_framework, publisher = @maison, admin2 = @0x789, a = @0x201, b = @0x202, c = @0x203)]
    fun property_many_holders_sales_and_handover(fx: &signer, publisher: &signer, admin2: &signer, a: &signer,
                                                 b: &signer, c: &signer) {
        let sk = key_setup(fx, publisher);
        let bps = 600;
        mint_c(&sk, a, b"m1", bps);
        let drawer = studio::drawer_of(s(b"m1"));
        let start = 10000000000;
        fund(@0x201, start); fund(@0x202, start); fund(@0x203, start);
        let funded = 3 * start;
        let dep = 0u64;
        let fees = 0u64;
        let h = 0;                                            // indice del titolare (a, b, c)
        let handed = false;
        let x = 41;
        let i = 0;
        while (i < 120) {
            x = next(x);
            if (i == 60) { handover(publisher, admin2); handed = true; };
            let op = x % 7;
            let holder = pick(h, a, b, c);
            if (op == 0 || op == 1) { let amt = x % 50000 + 1; pay(drawer, amt); dep = dep + amt; }
            else if (op == 2) {
                if (bal(drawer) > 0) studio::withdraw_royalties(holder, s(b"m1"), apt());
            } else if (op == 3) {
                let (_, m) = due(b"m1");
                if (m > 0) studio::withdraw_maison_royalties(if (handed) admin2 else publisher, s(b"m1"));
            } else {
                // v5 finale: il diritto cambia titolare solo vendendolo (da 0,1 APT)
                let to = (h + 1 + x % 2) % 3;
                let price = MIN_RIGHT_PRICE + x % 30000000;
                studio::list_right(holder, s(b"m1"), price);
                studio::buy_right(pick(to, a, b, c), s(b"m1"), price);
                fees = fees + price / 100;
                h = to;
            };
            assert!(holder_of(b"m1") == signer::address_of(pick(h, a, b, c)), 200);
            assert!(option::is_none(&studio::right_listing(s(b"m1"))), 201);
            let everyone = bal(@0x201) + bal(@0x202) + bal(@0x203) + bal(@maison) + bal(@0x789) + bal(drawer);
            assert!(everyone == funded + dep, 202);
            check_books(b"m1", dep);
            i = i + 1;
        };
        if (bal(drawer) > 0) studio::withdraw_royalties(pick(h, a, b, c), s(b"m1"), apt());
        let maison_all = (((dep as u128) * 250 / ((250 + bps) as u128)) as u64);
        assert!(bal(@maison) + bal(@0x789) == maison_all + fees, 203);
        let (tm, th) = studio::royalty_taken(s(b"m1"));
        assert!(tm == (maison_all as u128) && th == ((dep - maison_all) as u128), 204);
        assert!(bal(drawer) == 0, 205);
        // il giro ha davvero fatto vendite e ritiri di entrambe le parti
        assert!(fees > 0 && bal(@0x789) > 0 && th > 0, 206);
        assert!(vector::length(&event::emitted_events<studio::RightSold>()) > 10, 207);
    }

    // Attacco: il titolare salda di continuo (si rivende il diritto fra due suoi wallet, con
    // versamenti da 1 octa) per prendersi l'arrotondamento a ogni giro. Coi conti cumulativi non
    // guadagna niente: alla fine la Maison ha esattamente la sua quota del totale (più l'1% delle vendite).
    #[test(fx = @aptos_framework, publisher = @maison, w1 = @0x301, w2 = @0x302)]
    fun rounding_game_with_own_wallets_gains_nothing(fx: &signer, publisher: &signer, w1: &signer, w2: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, w1, b"a1", 1000);                         // un quinto alla Maison
        let drawer = studio::drawer_of(s(b"a1"));
        fund(@0x301, 1000000000); fund(@0x302, 1000000000);
        let i = 0;
        while (i < 40) {
            pay(drawer, 1);
            if (i % 2 == 0) {
                studio::list_right(w1, s(b"a1"), MIN_RIGHT_PRICE); studio::buy_right(w2, s(b"a1"), MIN_RIGHT_PRICE);
            } else {
                studio::list_right(w2, s(b"a1"), MIN_RIGHT_PRICE); studio::buy_right(w1, s(b"a1"), MIN_RIGHT_PRICE);
            };
            i = i + 1;
        };
        pay(drawer, 10);
        studio::withdraw_royalties(w1, s(b"a1"), apt());
        let fees = 40 * (MIN_RIGHT_PRICE / 100);
        assert!(bal(@maison) == 10 + fees, 0);               // 50 / 5, più le commissioni
        assert!(bal(@0x301) + bal(@0x302) == 2000000000 + 40 - fees, 1);
    }

    // Nessun overflow: il totale cumulativo supera un u64 (i conti sono a 128 bit).
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    fun cumulative_total_beyond_u64(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", 1000);                       // un quinto alla Maison
        let drawer = studio::drawer_of(s(b"a1"));
        pay(drawer, 9223372036854775808);                     // 2^63
        studio::withdraw_maison_royalties(publisher, s(b"a1"));
        studio::withdraw_royalties(user, s(b"a1"), apt());
        pay(drawer, 9223372036854775808);                     // altri 2^63: totale 2^64
        let (h, m) = due(b"a1");
        assert!(h + m == 9223372036854775808, 0);
        studio::withdraw_royalties(user, s(b"a1"), apt());
        let (tm, th) = studio::royalty_taken(s(b"a1"));
        assert!(tm + th == 18446744073709551616, 1);
        assert!(tm == 3689348814741910323, 2);               // floor(2^64 / 5)
        assert!(bal(@maison) == 3689348814741910323, 3);
    }

    // =====================================================================
    // C. Vendita del diritto a prezzo fisso (da 0,1 APT a 10 milioni di APT)
    // =====================================================================

    const P: u64 = 10000000;                                  // 0,1 APT: il prezzo minimo

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, buyer = @0x456)]
    fun right_sale_pays_fee_seller_and_settles(fx: &signer, publisher: &signer, user: &signer, buyer: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", 250);                        // metà e metà
        let drawer = studio::drawer_of(s(b"a1"));
        pay(drawer, 1000);                                    // maturato prima della vendita
        let price = 1000000000;                               // 10 APT
        studio::list_right(user, s(b"a1"), price);
        assert!(studio::right_listing(s(b"a1")) == option::some(price), 0);
        assert!(event::was_event_emitted(&studio::right_listed_event(s(b"a1"), @0x123, price)), 1);
        fund(@0x456, 2 * price);
        studio::buy_right(buyer, s(b"a1"), price);
        // royalty maturate: 500 al venditore, 500 alla Maison; prezzo: 1% alla Maison, il resto al venditore
        assert!(bal(@0x123) == 500 + 990000000, 2);
        assert!(bal(@maison) == 500 + 10000000, 3);
        assert!(bal(@0x456) == price && bal(drawer) == 0, 4);
        assert!(holder_of(b"a1") == @0x456, 5);
        assert!(option::is_none(&studio::right_listing(s(b"a1"))), 6);
        assert!(event::was_event_emitted(&studio::royalty_withdrawn_event(
            s(b"a1"), @0xa, @maison, 500, @0x123, 500, @0x456)), 7);
        assert!(event::was_event_emitted(&studio::right_sold_event(
            s(b"a1"), @0x123, @0x456, price, 10000000, @maison, 990000000)), 8);
        assert!(event::was_event_emitted(&studio::right_unlisted_event(s(b"a1"), @0x123)), 9);
        // da qui le royalty sono del compratore
        pay(drawer, 200);
        studio::withdraw_royalties(buyer, s(b"a1"), apt());
        assert!(bal(@0x456) == price + 100 && bal(@maison) == 10000600, 10);
    }

    // L'1% per difetto, il resto al venditore: mai un octa perso.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, buyer = @0x456)]
    fun right_fee_rounding(fx: &signer, publisher: &signer, user: &signer, buyer: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", 250);
        fund(@0x456, 20000000);
        studio::list_right(user, s(b"a1"), 10000199);
        studio::buy_right(buyer, s(b"a1"), 10000199);
        assert!(bal(@maison) == 100001 && bal(@0x123) == 9900198, 0);
        assert!(bal(@0x456) == 20000000 - 10000199, 1);
        assert!(event::was_event_emitted(&studio::right_sold_event(
            s(b"a1"), @0x123, @0x456, 10000199, 100001, @maison, 9900198)), 2);
    }

    // Prezzo minimo: 0,1 APT passa; un octa in meno no.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, buyer = @0x456)]
    fun right_min_price_ok(fx: &signer, publisher: &signer, user: &signer, buyer: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", 250);
        fund(@0x456, P);
        studio::list_right(user, s(b"a1"), 10000000);
        studio::buy_right(buyer, s(b"a1"), 10000000);
        assert!(bal(@maison) == 100000 && bal(@0x123) == 9900000 && bal(@0x456) == 0, 0);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 26, location = maison::studio)]
    fun right_price_below_min_forbidden(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", 250);
        studio::list_right(user, s(b"a1"), 9999999);
    }

    // Il prezzo più alto ammesso passa, con la commissione esatta.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, buyer = @0x456)]
    fun right_max_price(fx: &signer, publisher: &signer, user: &signer, buyer: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", 250);
        fund(@0x456, MAX_RIGHT_PRICE);
        studio::list_right(user, s(b"a1"), MAX_RIGHT_PRICE);
        studio::buy_right(buyer, s(b"a1"), MAX_RIGHT_PRICE);
        assert!(bal(@maison) == MAX_RIGHT_PRICE / 100, 0);
        assert!(bal(@0x123) == MAX_RIGHT_PRICE - MAX_RIGHT_PRICE / 100 && bal(@0x456) == 0, 1);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 26, location = maison::studio)]
    fun right_price_zero_forbidden(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", 250);
        studio::list_right(user, s(b"a1"), 0);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 26, location = maison::studio)]
    fun right_price_over_cap_forbidden(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", 250);
        studio::list_right(user, s(b"a1"), MAX_RIGHT_PRICE + 1);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, buyer = @0x456)]
    #[expected_failure(abort_code = 25, location = maison::studio)]
    fun buyer_wrong_price_aborts(fx: &signer, publisher: &signer, user: &signer, buyer: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", 250);
        fund(@0x456, 10 * P);
        studio::list_right(user, s(b"a1"), 2 * P);
        studio::buy_right(buyer, s(b"a1"), 2 * P - 1);
    }

    // Il venditore alza il prezzo un attimo prima: la transazione del compratore (col prezzo vecchio) si ferma.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, buyer = @0x456)]
    #[expected_failure(abort_code = 25, location = maison::studio)]
    fun price_change_front_run_is_stopped(fx: &signer, publisher: &signer, user: &signer, buyer: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", 250);
        fund(@0x456, 10 * P);
        studio::list_right(user, s(b"a1"), P);
        studio::list_right(user, s(b"a1"), 5 * P);
        assert!(event::was_event_emitted(&studio::right_listed_event(s(b"a1"), @0x123, 5 * P)), 0);
        studio::buy_right(buyer, s(b"a1"), P);
    }

    // Prezzo cambiato e compratore che vede quello nuovo: passa.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, buyer = @0x456)]
    fun relist_changes_price(fx: &signer, publisher: &signer, user: &signer, buyer: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", 250);
        fund(@0x456, 10 * P);
        studio::list_right(user, s(b"a1"), 2 * P);
        studio::list_right(user, s(b"a1"), P);
        studio::buy_right(buyer, s(b"a1"), P);
        assert!(holder_of(b"a1") == @0x456 && bal(@0x123) == 9900000 && bal(@maison) == 100000, 0);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, buyer = @0x456)]
    #[expected_failure(abort_code = 24, location = maison::studio)]
    fun buy_unlisted_aborts(fx: &signer, publisher: &signer, user: &signer, buyer: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", 250);
        fund(@0x456, 10 * P);
        studio::buy_right(buyer, s(b"a1"), P);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, buyer = @0x456)]
    #[expected_failure(abort_code = 24, location = maison::studio)]
    fun unlisted_right_cannot_be_bought(fx: &signer, publisher: &signer, user: &signer, buyer: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", 250);
        fund(@0x456, 10 * P);
        studio::list_right(user, s(b"a1"), P);
        studio::unlist_right(user, s(b"a1"));
        assert!(event::was_event_emitted(&studio::right_unlisted_event(s(b"a1"), @0x123)), 0);
        assert!(option::is_none(&studio::right_listing(s(b"a1"))), 1);
        studio::buy_right(buyer, s(b"a1"), P);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 24, location = maison::studio)]
    fun unlist_when_not_listed_aborts(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", 250);
        studio::unlist_right(user, s(b"a1"));
    }

    // Il titolare non compra il suo stesso diritto con lo stesso wallet (pagherebbe solo la commissione).
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 27, location = maison::studio)]
    fun holder_cannot_buy_own_right(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", 250);
        fund(@0x123, 10 * P);
        studio::list_right(user, s(b"a1"), P);
        studio::buy_right(user, s(b"a1"), P);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, stranger = @0x456)]
    #[expected_failure(abort_code = 23, location = maison::studio)]
    fun stranger_cannot_list(fx: &signer, publisher: &signer, user: &signer, stranger: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", 250);
        studio::list_right(stranger, s(b"a1"), P);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 23, location = maison::studio)]
    fun admin_cannot_list_someone_elses_right(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", 250);
        studio::list_right(publisher, s(b"a1"), P);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, stranger = @0x456)]
    #[expected_failure(abort_code = 23, location = maison::studio)]
    fun stranger_cannot_unlist(fx: &signer, publisher: &signer, user: &signer, stranger: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", 250);
        studio::list_right(user, s(b"a1"), P);
        studio::unlist_right(stranger, s(b"a1"));
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, buyer = @0x456)]
    #[expected_failure(abort_code = 11, location = maison::studio)]
    fun buy_right_of_unminted_fails(fx: &signer, publisher: &signer, user: &signer, buyer: &signer) {
        let _sk = key_setup(fx, publisher);
        let _ = user;
        fund(@0x456, P);
        studio::buy_right(buyer, s(b"ghost"), P);
    }

    // Compratore senza fondi: si ferma tutto (niente cambia di mano, niente saldo pagato).
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, buyer = @0x456)]
    #[expected_failure(abort_code = 65540, location = aptos_framework::fungible_asset)]   // EINSUFFICIENT_BALANCE
    fun buyer_without_funds_aborts(fx: &signer, publisher: &signer, user: &signer, buyer: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", 250);
        fund(@0x456, P - 1);
        studio::list_right(user, s(b"a1"), P);
        studio::buy_right(buyer, s(b"a1"), P);
    }

    // Venduto: l'ex titolare non ritira più, né rimette in vendita.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, buyer = @0x456)]
    #[expected_failure(abort_code = 23, location = maison::studio)]
    fun seller_cannot_withdraw_after_sale(fx: &signer, publisher: &signer, user: &signer, buyer: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", 250);
        fund(@0x456, P);
        studio::list_right(user, s(b"a1"), P);
        studio::buy_right(buyer, s(b"a1"), P);
        pay(studio::drawer_of(s(b"a1")), 100);
        studio::withdraw_royalties(user, s(b"a1"), apt());
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, buyer = @0x456)]
    #[expected_failure(abort_code = 23, location = maison::studio)]
    fun seller_cannot_relist_after_sale(fx: &signer, publisher: &signer, user: &signer, buyer: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", 250);
        fund(@0x456, P);
        studio::list_right(user, s(b"a1"), P);
        studio::buy_right(buyer, s(b"a1"), P);
        studio::list_right(user, s(b"a1"), P);
    }

    // La vendita non sopravvive alla vendita: un terzo non ricompra al prezzo vecchio.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, buyer = @0x456, third = @0x789)]
    #[expected_failure(abort_code = 24, location = maison::studio)]
    fun listing_gone_after_sale(fx: &signer, publisher: &signer, user: &signer, buyer: &signer, third: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", 250);
        fund(@0x456, P);
        fund(@0x789, P);
        studio::list_right(user, s(b"a1"), P);
        studio::buy_right(buyer, s(b"a1"), P);
        studio::buy_right(third, s(b"a1"), P);
    }

    // Rivendita: chi ha comprato rivende; commissione e saldo di nuovo, al nuovo venditore.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, buyer = @0x456, third = @0x789)]
    fun buyer_can_resell(fx: &signer, publisher: &signer, user: &signer, buyer: &signer, third: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", 750);                        // un quarto alla Maison
        let drawer = studio::drawer_of(s(b"a1"));
        fund(@0x456, 1000000000);
        fund(@0x789, 3000000000);
        studio::list_right(user, s(b"a1"), 1000000000);
        studio::buy_right(buyer, s(b"a1"), 1000000000);       // 1% = 10000000
        pay(drawer, 4000);                                    // 1000 Maison, 3000 al compratore
        studio::list_right(buyer, s(b"a1"), 2000000000);
        studio::buy_right(third, s(b"a1"), 2000000000);       // 1% = 20000000, e saldo 3000 + 1000
        assert!(holder_of(b"a1") == @0x789, 0);
        assert!(bal(@0x456) == 1980000000 + 3000, 1);
        assert!(bal(@0x123) == 990000000, 2);
        assert!(bal(@maison) == 10000000 + 20000000 + 1000, 3);
        assert!(bal(@0x789) == 1000000000 && bal(drawer) == 0, 4);
        assert!(event::was_event_emitted(&studio::right_sold_event(
            s(b"a1"), @0x456, @0x789, 2000000000, 20000000, @maison, 1980000000)), 5);
        // e il primo creatore resta scritto come primo creatore
        let (_, creator, _, _, _) = studio::royalty_info(s(b"a1"));
        assert!(creator == @0x123, 6);
    }

    // Il primo creatore può ricomprare il diritto che aveva venduto.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, buyer = @0x456)]
    fun creator_can_buy_back(fx: &signer, publisher: &signer, user: &signer, buyer: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", 250);
        fund(@0x456, 2 * P);
        studio::list_right(user, s(b"a1"), 2 * P);
        studio::buy_right(buyer, s(b"a1"), 2 * P);            // user 19800000, Maison 200000
        studio::list_right(buyer, s(b"a1"), P);
        studio::buy_right(user, s(b"a1"), P);                 // buyer 9900000, Maison 100000
        assert!(holder_of(b"a1") == @0x123, 0);
        assert!(bal(@0x123) == 19800000 - P && bal(@0x456) == 9900000 && bal(@maison) == 300000, 1);
    }

    // Vendita con cassetto vuoto: nessun saldo, nessun evento di ritiro, solo la vendita.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, buyer = @0x456)]
    fun sale_with_empty_drawer(fx: &signer, publisher: &signer, user: &signer, buyer: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", 250);
        fund(@0x456, P);
        studio::list_right(user, s(b"a1"), P);
        studio::buy_right(buyer, s(b"a1"), P);
        assert!(holder_of(b"a1") == @0x456, 0);
        assert!(vector::is_empty(&event::emitted_events<studio::RoyaltyWithdrawn>()), 1);
    }

    // La commissione della vendita va all'amministratore di quel momento.
    #[test(fx = @aptos_framework, publisher = @maison, admin2 = @0x789, user = @0x123, buyer = @0x456)]
    fun sale_fee_goes_to_current_admin(fx: &signer, publisher: &signer, admin2: &signer, user: &signer,
                                       buyer: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", 250);
        pay(studio::drawer_of(s(b"a1")), 1000);
        handover(publisher, admin2);
        fund(@0x456, P);
        studio::list_right(user, s(b"a1"), P);
        studio::buy_right(buyer, s(b"a1"), P);
        assert!(bal(@0x789) == 100000 + 500 && bal(@maison) == 0, 0);
    }

    // =====================================================================
    // D. Il diritto cambia titolare SOLO con la vendita (niente regali: l'1% non si aggira)
    // =====================================================================

    // Chi cambia wallet vende a se stesso (al nuovo wallet): paga l'1%, e prima del cambio il cassetto
    // si salda verso il vecchio wallet.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, new_wallet = @0x124)]
    fun changing_wallet_is_a_sale_to_self(fx: &signer, publisher: &signer, user: &signer, new_wallet: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", 250);
        let drawer = studio::drawer_of(s(b"a1"));
        pay(drawer, 1000);
        fund(@0x124, P);
        studio::list_right(user, s(b"a1"), P);
        studio::buy_right(new_wallet, s(b"a1"), P);
        assert!(holder_of(b"a1") == @0x124, 0);
        assert!(bal(@0x123) == 500 + 9900000 && bal(@maison) == 500 + 100000 && bal(drawer) == 0, 1);
        assert!(event::was_event_emitted(&studio::royalty_withdrawn_event(
            s(b"a1"), @0xa, @maison, 500, @0x123, 500, @0x124)), 2);
        // al nuovo wallet solo il futuro
        pay(drawer, 300);
        studio::withdraw_royalties(new_wallet, s(b"a1"), apt());
        assert!(bal(@0x124) == 150 && bal(@maison) == 100650, 3);
    }

    // Il nuovo titolare, appena comprato il diritto, non trova niente: era tutto del vecchio.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, buyer = @0x456)]
    #[expected_failure(abort_code = 18, location = maison::studio)]
    fun new_holder_gets_nothing_from_the_past(fx: &signer, publisher: &signer, user: &signer, buyer: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", 250);
        pay(studio::drawer_of(s(b"a1")), 1000);
        fund(@0x456, P);
        studio::list_right(user, s(b"a1"), P);
        studio::buy_right(buyer, s(b"a1"), P);
        studio::withdraw_royalties(buyer, s(b"a1"), apt());
    }

    // Né l'amministratore né altri possono spostare il diritto: l'unica strada è comprarlo.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 24, location = maison::studio)]
    fun admin_cannot_take_someone_elses_right(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", 250);
        fund(@maison, P);
        studio::buy_right(publisher, s(b"a1"), P);
    }

    // =====================================================================
    // E. Dopo l'eliminazione e in pausa
    // =====================================================================

    // burn toglie la vendita del diritto in corso (evento RightUnlisted), anche se a eliminare è il
    // proprietario del token e il titolare è un altro.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, owner2 = @0x456)]
    fun burn_removes_right_listing(fx: &signer, publisher: &signer, user: &signer, owner2: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_c(&sk, user, b"a1", 250);
        let _ = owner2;
        studio::list_right(user, s(b"a1"), P);
        studio::burn(user, tok);   // studio v6: elimina solo chi tiene opera E diritto (o royalty del creatore 0)
        assert!(option::is_none(&studio::right_listing(s(b"a1"))), 0);
        assert!(event::was_event_emitted(&studio::right_unlisted_event(s(b"a1"), @0x123)), 1);
        assert!(holder_of(b"a1") == @0x123, 2);
    }

    // Studio v6 (19 dic): il diritto è di un'altra persona -> chi tiene l'opera non la elimina (34), e nulla cambia.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, buyer = @0x456)]
    #[expected_failure(abort_code = 34, location = maison::studio)]
    fun owner_cannot_burn_when_right_was_sold(fx: &signer, publisher: &signer, user: &signer, buyer: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_c(&sk, user, b"a1", 250);
        fund(@0x456, P);
        studio::list_right(user, s(b"a1"), P);
        studio::buy_right(buyer, s(b"a1"), P);
        studio::burn(user, tok);
    }

    // Opera regalata, diritto rimasto al creatore: il nuovo proprietario non la elimina (34).
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, owner2 = @0x456)]
    #[expected_failure(abort_code = 34, location = maison::studio)]
    fun new_owner_cannot_burn_creators_right(fx: &signer, publisher: &signer, user: &signer, owner2: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_c(&sk, user, b"a1", 1000);
        object::transfer(user, object::address_to_object<Token>(tok), @0x456);
        studio::burn(owner2, tok);
    }

    // Royalty del creatore a 0: il diritto non rende nulla, chi tiene l'opera la elimina anche se il titolare è un altro.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, owner2 = @0x456)]
    fun new_owner_burns_when_creator_royalty_is_zero(fx: &signer, publisher: &signer, user: &signer, owner2: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_c(&sk, user, b"a1", 0);
        object::transfer(user, object::address_to_object<Token>(tok), @0x456);
        studio::burn(owner2, tok);
        assert!(!object::is_object(tok), 0);
    }

    // ===== v6: vendita del diritto riservata a un indirizzo (anche per accettare un'offerta) =====

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, buyer = @0x456)]
    fun reserved_sale_only_that_buyer(fx: &signer, publisher: &signer, user: &signer, buyer: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", 250);
        studio::list_right_to(user, s(b"a1"), P, @0x456);
        assert!(studio::right_reserved_for(s(b"a1")) == option::some(@0x456), 0);
        assert!(event::was_event_emitted(&studio::right_reserved_event(s(b"a1"), @0x123, P, @0x456)), 1);
        assert!(event::was_event_emitted(&studio::right_listed_event(s(b"a1"), @0x123, P)), 2);
        fund(@0x456, P);
        studio::buy_right(buyer, s(b"a1"), P);
        assert!(holder_of(b"a1") == @0x456, 3);
        assert!(option::is_none(&studio::right_listing(s(b"a1"))) && option::is_none(&studio::right_reserved_for(s(b"a1"))), 4);
        assert!(bal(@0x123) == P - P / 100 && bal(@maison) == P / 100, 5);   // stessa 1% della vendita normale
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, other = @0x789)]
    #[expected_failure(abort_code = 36, location = maison::studio)]
    fun reserved_sale_refuses_anyone_else(fx: &signer, publisher: &signer, user: &signer, other: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", 250);
        studio::list_right_to(user, s(b"a1"), P, @0x456);
        fund(@0x789, P);
        studio::buy_right(other, s(b"a1"), P);
    }

    // Una vendita per tutti dopo la riserva la toglie; unlist toglie tutto; una nuova riserva sostituisce la vecchia.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, other = @0x789)]
    fun reserve_then_public_then_reserve_again(fx: &signer, publisher: &signer, user: &signer, other: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", 250);
        studio::list_right_to(user, s(b"a1"), P, @0x456);
        studio::list_right(user, s(b"a1"), 2 * P);
        assert!(option::is_none(&studio::right_reserved_for(s(b"a1"))), 0);
        studio::list_right_to(user, s(b"a1"), P, @0x456);
        studio::list_right_to(user, s(b"a1"), P, @0x789);
        assert!(studio::right_reserved_for(s(b"a1")) == option::some(@0x789), 1);
        studio::unlist_right(user, s(b"a1"));
        assert!(option::is_none(&studio::right_listing(s(b"a1"))) && option::is_none(&studio::right_reserved_for(s(b"a1"))), 2);
        studio::list_right(user, s(b"a1"), P);
        fund(@0x789, P);
        studio::buy_right(other, s(b"a1"), P);       // per tutti: nessuna riserva rimasta
        assert!(holder_of(b"a1") == @0x789, 3);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 35, location = maison::studio)]
    fun reserve_to_self_refused(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", 250);
        studio::list_right_to(user, s(b"a1"), P, @0x123);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 35, location = maison::studio)]
    fun reserve_to_zero_refused(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", 250);
        studio::list_right_to(user, s(b"a1"), P, @0x0);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 35, location = maison::studio)]
    fun reserve_to_attic_refused(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", 250);
        studio::list_right_to(user, s(b"a1"), P, @0xffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 35, location = maison::studio)]
    fun reserve_to_drawer_refused(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", 250);
        studio::list_right_to(user, s(b"a1"), P, studio::drawer_of(s(b"a1")));
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, thief = @0x789)]
    #[expected_failure(abort_code = 23, location = maison::studio)]
    fun only_holder_reserves(fx: &signer, publisher: &signer, user: &signer, thief: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", 250);
        studio::list_right_to(thief, s(b"a1"), P, @0x789);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 26, location = maison::studio)]
    fun reserved_price_floor(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", 250);
        studio::list_right_to(user, s(b"a1"), P - 1, @0x456);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 33, location = maison::studio)]
    fun no_reserved_sale_after_burn(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_c(&sk, user, b"a1", 250);
        studio::burn(user, tok);
        studio::list_right_to(user, s(b"a1"), P, @0x456);
    }

    // Burn toglie anche la riserva; il prezzo sbagliato non passa nemmeno per l'indirizzo riservato.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    fun burn_clears_reservation(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_c(&sk, user, b"a1", 250);
        studio::list_right_to(user, s(b"a1"), P, @0x456);
        studio::burn(user, tok);
        assert!(option::is_none(&studio::right_reserved_for(s(b"a1"))), 0);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, buyer = @0x456)]
    #[expected_failure(abort_code = 25, location = maison::studio)]
    fun reserved_buyer_must_pay_the_listed_price(fx: &signer, publisher: &signer, user: &signer, buyer: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", 250);
        studio::list_right_to(user, s(b"a1"), 2 * P, @0x456);
        fund(@0x456, 2 * P);
        studio::buy_right(buyer, s(b"a1"), P);
    }

    // La pausa non ferma la vendita riservata (come tutto il resto delle royalty).
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, buyer = @0x456)]
    fun reserved_sale_works_while_paused(fx: &signer, publisher: &signer, user: &signer, buyer: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", 250);
        studio::set_paused(publisher, true);
        studio::list_right_to(user, s(b"a1"), P, @0x456);
        fund(@0x456, P);
        studio::buy_right(buyer, s(b"a1"), P);
        assert!(holder_of(b"a1") == @0x456, 0);
    }

    // can_burn dice esattamente quello che burn accetta.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, buyer = @0x456)]
    fun can_burn_matches_burn(fx: &signer, publisher: &signer, user: &signer, buyer: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_c(&sk, user, b"a1", 250);
        let free = mint_c(&sk, user, b"a2", 0);
        assert!(studio::can_burn(tok, @0x123) && !studio::can_burn(tok, @0x456), 0);
        object::transfer(user, object::address_to_object<Token>(tok), @0x456);
        object::transfer(user, object::address_to_object<Token>(free), @0x456);
        assert!(!studio::can_burn(tok, @0x456) && !studio::can_burn(tok, @0x123), 1);   // opera a uno, diritto all'altro
        assert!(studio::can_burn(free, @0x456), 2);                                      // royalty del creatore 0
        fund(@0x456, P);
        studio::list_right(user, s(b"a1"), P);
        studio::buy_right(buyer, s(b"a1"), P);
        assert!(studio::can_burn(tok, @0x456), 3);
        studio::burn(buyer, tok);
        assert!(!studio::can_burn(tok, @0x456) && !studio::can_burn(@0xdead, @0x456), 4);   // eliminata / non un'opera
    }

    // Chi ha comprato opera E diritto la elimina; i ritiri del cassetto restano aperti.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, buyer = @0x456)]
    fun owner_with_right_can_burn(fx: &signer, publisher: &signer, user: &signer, buyer: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_c(&sk, user, b"a1", 250);
        fund(@0x456, P);
        studio::list_right(user, s(b"a1"), P);
        studio::buy_right(buyer, s(b"a1"), P);
        object::transfer(user, object::address_to_object<Token>(tok), @0x456);
        studio::burn(buyer, tok);
        assert!(!object::is_object(tok), 0);
    }

    // burn senza vendita in corso: nessun RightUnlisted.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    fun burn_without_listing_emits_no_unlisted(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_c(&sk, user, b"a1", 250);
        studio::burn(user, tok);
        assert!(vector::is_empty(&event::emitted_events<studio::RightUnlisted>()), 0);
    }

    // Il front-run della revisione (R-2): il venditore elimina l'opera subito prima della compera.
    // Ora la compera si ferma: il compratore non paga un diritto senza royalty future.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, buyer = @0x456)]
    #[expected_failure(abort_code = 33, location = maison::studio)]
    fun buy_right_after_burn_refused(fx: &signer, publisher: &signer, user: &signer, buyer: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_c(&sk, user, b"a1", 250);
        studio::list_right(user, s(b"a1"), P);
        studio::burn(user, tok);
        fund(@0x456, P);
        studio::buy_right(buyer, s(b"a1"), P);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 33, location = maison::studio)]
    fun list_right_after_burn_refused(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_c(&sk, user, b"a1", 250);
        studio::burn(user, tok);
        studio::list_right(user, s(b"a1"), P);
    }

    // I ritiri restano aperti dopo l'eliminazione: maturato prima e arrivato dopo (una vendita in ritardo).
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    fun withdrawals_work_after_burn(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_c(&sk, user, b"a1", 250);
        let drawer = studio::drawer_of(s(b"a1"));
        pay(drawer, 1000);
        studio::burn(user, tok);
        assert!(holder_of(b"a1") == @0x123, 0);
        let (h, m) = due(b"a1");
        assert!(h == 500 && m == 500, 1);
        studio::withdraw_maison_royalties(publisher, s(b"a1"));
        pay(drawer, 100);
        studio::withdraw_royalties(user, s(b"a1"), apt());
        assert!(bal(@0x123) == 550 && bal(@maison) == 550 && bal(drawer) == 0, 2);
    }

    // Diritto venduto, poi opera eliminata: il compratore continua a ritirare quello che arriva.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, buyer = @0x456)]
    fun buyer_withdraws_after_burn(fx: &signer, publisher: &signer, user: &signer, buyer: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_c(&sk, user, b"a1", 250);
        fund(@0x456, P);
        studio::list_right(user, s(b"a1"), P);
        studio::buy_right(buyer, s(b"a1"), P);
        object::transfer(user, object::address_to_object<Token>(tok), @0x456);   // studio v6: opera e diritto insieme
        studio::burn(buyer, tok);
        pay(studio::drawer_of(s(b"a1")), 10);
        studio::withdraw_royalties(buyer, s(b"a1"), apt());
        assert!(bal(@0x456) == 5, 0);
    }

    // La pausa (anche messa dal guardiano) non ferma niente delle royalty né la soffitta.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, buyer = @0x456, guard = @0x999)]
    fun royalty_and_attic_work_while_paused(fx: &signer, publisher: &signer, user: &signer, buyer: &signer,
                                            guard: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_c(&sk, user, b"a1", 250);
        studio::set_guardian(publisher, @0x999);
        studio::pause(guard);
        assert!(studio::is_paused(), 0);
        let drawer = studio::drawer_of(s(b"a1"));
        pay(drawer, 1000);
        studio::withdraw_maison_royalties(publisher, s(b"a1"));
        studio::withdraw_royalties(user, s(b"a1"), apt());
        fund(@0x456, P);
        studio::list_right(user, s(b"a1"), 2 * P);
        studio::unlist_right(user, s(b"a1"));
        studio::list_right(user, s(b"a1"), P);
        studio::buy_right(buyer, s(b"a1"), P);
        assert!(holder_of(b"a1") == @0x456, 1);
        // in pausa anche l'eliminazione e i ritiri dopo (studio v6: chi elimina tiene opera e diritto)
        object::transfer(user, object::address_to_object<Token>(tok), @0x456);
        studio::burn(buyer, tok);
        pay(drawer, 10);
        studio::withdraw_royalties(buyer, s(b"a1"), apt());
        let cref = object::create_object(@0x123);
        let o = object::address_from_constructor_ref(&cref);
        studio::send_to_attic(user, vector[o]);
        assert!(object::owner(object::address_to_object<ObjectCore>(o)) == NOBODY, 2);
    }

    // =====================================================================
    // F. Soffitta
    // =====================================================================

    // Un NFT di un'altra collezione (standard Digital Asset), di un altro creatore.
    fun foreign_nft(artist: &signer, name: vector<u8>, to: address): address {
        if (!object::is_object(collection::create_collection_address(&signer::address_of(artist), &s(b"Other")))) {
            collection::create_unlimited_collection(artist, s(b"d"), s(b"Other"), option::none(), s(b"u"));
        };
        let cref = token::create_named_token(artist, s(b"Other"), s(b"d"), s(name), option::none(), s(b"u"));
        let t = object::object_from_constructor_ref<Token>(&cref);
        object::transfer(artist, t, to);
        object::object_address(&t)
    }

    fun owner_of(a: address): address { object::owner(object::address_to_object<ObjectCore>(a)) }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, artist = @0x777)]
    fun attic_sends_several_objects(fx: &signer, publisher: &signer, user: &signer, artist: &signer) {
        let _sk = key_setup(fx, publisher);
        let t1 = foreign_nft(artist, b"one", @0x123);
        let t2 = foreign_nft(artist, b"two", @0x123);
        let o3 = object::address_from_constructor_ref(&object::create_object(@0x123));
        let list = vector[t1, t2, o3];
        studio::send_to_attic(user, list);
        assert!(owner_of(t1) == NOBODY && owner_of(t2) == NOBODY && owner_of(o3) == NOBODY, 0);
        assert!(event::was_event_emitted(&studio::sent_to_attic_event(@0x123, list)), 1);
    }

    // Il massimo per transazione: 50.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    fun attic_accepts_fifty(fx: &signer, publisher: &signer, user: &signer) {
        let _sk = key_setup(fx, publisher);
        let list = vector::empty<address>();
        let i = 0;
        while (i < 50) {
            vector::push_back(&mut list, object::address_from_constructor_ref(&object::create_object(@0x123)));
            i = i + 1;
        };
        studio::send_to_attic(user, list);
        assert!(owner_of(*vector::borrow(&list, 49)) == NOBODY, 0);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 28, location = maison::studio)]
    fun attic_refuses_fifty_one(fx: &signer, publisher: &signer, user: &signer) {
        let _sk = key_setup(fx, publisher);
        let list = vector::empty<address>();
        let i = 0;
        while (i < 51) {
            vector::push_back(&mut list, object::address_from_constructor_ref(&object::create_object(@0x123)));
            i = i + 1;
        };
        studio::send_to_attic(user, list);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 28, location = maison::studio)]
    fun attic_refuses_empty_list(fx: &signer, publisher: &signer, user: &signer) {
        let _sk = key_setup(fx, publisher);
        studio::send_to_attic(user, vector[]);
    }

    // Un oggetto di un altro: si ferma tutto (anche gli oggetti propri messi prima nell'elenco restano).
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, artist = @0x777)]
    #[expected_failure(abort_code = 9, location = maison::studio)]
    fun attic_refuses_objects_of_others(fx: &signer, publisher: &signer, user: &signer, artist: &signer) {
        let _sk = key_setup(fx, publisher);
        let mine = foreign_nft(artist, b"mine", @0x123);
        let theirs = foreign_nft(artist, b"theirs", @0x456);
        studio::send_to_attic(user, vector[mine, theirs]);
    }

    // Lo stesso oggetto due volte: la seconda volta non è più suo.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 9, location = maison::studio)]
    fun attic_refuses_duplicates(fx: &signer, publisher: &signer, user: &signer) {
        let _sk = key_setup(fx, publisher);
        let o = object::address_from_constructor_ref(&object::create_object(@0x123));
        studio::send_to_attic(user, vector[o, o]);
    }

    // Solo oggetti posseduti DIRETTAMENTE: uno dentro una "scatola" propria no (si manda la scatola).
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 9, location = maison::studio)]
    fun attic_refuses_nested_objects(fx: &signer, publisher: &signer, user: &signer) {
        let _sk = key_setup(fx, publisher);
        let boxx = object::address_from_constructor_ref(&object::create_object(@0x123));
        let inner = object::address_from_constructor_ref(&object::create_object(boxx));
        studio::send_to_attic(user, vector[inner]);
    }

    // Un oggetto col trasferimento libero spento (per esempio "soulbound") non si manda in soffitta.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 29, location = maison::studio)]
    fun attic_refuses_untransferable(fx: &signer, publisher: &signer, user: &signer) {
        let _sk = key_setup(fx, publisher);
        let cref = object::create_object(@0x123);
        object::disable_ungated_transfer(&object::generate_transfer_ref(&cref));
        studio::send_to_attic(user, vector[object::address_from_constructor_ref(&cref)]);
    }

    // Le opere vive di Maison.apt si eliminano con burn, non si mandano in soffitta.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 30, location = maison::studio)]
    fun attic_refuses_maison_artworks(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_c(&sk, user, b"a1", 250);
        studio::send_to_attic(user, vector[tok]);
    }

    // Un indirizzo che non è un oggetto (un conto, o un'opera già eliminata).
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 31, location = maison::studio)]
    fun attic_refuses_burned_artwork_address(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_c(&sk, user, b"a1", 250);
        studio::burn(user, tok);
        studio::send_to_attic(user, vector[tok]);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 31, location = maison::studio)]
    fun attic_refuses_plain_account(fx: &signer, publisher: &signer, user: &signer) {
        let _sk = key_setup(fx, publisher);
        studio::send_to_attic(user, vector[@0x123]);
    }

    // Il cassetto di un'opera non è di nessuno che firmi: nemmeno l'amministratore lo manda in soffitta.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 9, location = maison::studio)]
    fun attic_cannot_move_a_drawer(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", 250);
        studio::send_to_attic(publisher, vector[studio::drawer_of(s(b"a1"))]);
    }

    // Dalla soffitta non si torna: nemmeno l'ex proprietario lo riprende (nessuna "lapide" da togliere).
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, artist = @0x777)]
    #[expected_failure(abort_code = 65544, location = aptos_framework::object)]
    fun attic_is_final(fx: &signer, publisher: &signer, user: &signer, artist: &signer) {
        let _sk = key_setup(fx, publisher);
        let t = foreign_nft(artist, b"gone", @0x123);
        studio::send_to_attic(user, vector[t]);
        object::unburn(user, object::address_to_object<Token>(t));   // EOBJECT_NOT_BURNT
    }
}
