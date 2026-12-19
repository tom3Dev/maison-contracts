// Revisione indipendente della versione 5 (19 dic 2026).
// Ogni test PASSA con il contratto di oggi. Quelli marcati [TROVATO] dimostrano un comportamento
// da correggere o da dichiarare: dopo la correzione proposta vanno girati (expected_failure col
// nuovo codice). Gli altri dimostrano che un attacco provato NON riesce.
#[test_only]
module maison::review_v5_tests {
    const CANVAS: vector<u8> = x"0178da1d8b4b0ac0200c05af12720093fe36455df42a22add01f2ac6debeb5f0606098a75359a11efb990c6e39df3391882819d41557ea9999be02a1042fcb550d3230746d68b50bd1ed1edca72704f7fc88064724abdbcfbe93981bde";
    const CANVAS_HASH: vector<u8> = x"8eb0314ecf609db2ffbc79b2a046c287d00c12b68abda825555f71802e1ad1f1";
    const NOBODY: address = @0xffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff;
    use std::option;
    use std::signer;
    use std::string::{utf8, String};
    use aptos_std::ed25519;
    use aptos_framework::account;
    use aptos_framework::aptos_account;
    use aptos_framework::aptos_coin;
    use aptos_framework::aptos_coin::AptosCoin;
    use aptos_framework::chain_id;
    use aptos_framework::coin;
    use aptos_framework::fungible_asset::{Self, Metadata};
    use aptos_framework::object::{Self, Object, ObjectCore};
    use aptos_framework::primary_fungible_store;
    use aptos_framework::timestamp;
    use aptos_token_objects::collection;
    use aptos_token_objects::token::{Self, Token};
    use maison::studio;

    const CHAIN: u8 = 4;
    const URI: vector<u8> = b"https://maisonapt.app/m";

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

    fun pay(drawer: address, amount: u64) {
        primary_fungible_store::deposit(drawer, aptos_coin::mint_apt_fa_for_test(amount));
    }

    fun bal(addr: address): u64 { coin::balance<AptosCoin>(addr) }
    fun apt(): Object<Metadata> { object::address_to_object<Metadata>(@0xa) }
    fun s(b: vector<u8>): String { utf8(b) }
    fun owner_of(a: address): address { object::owner(object::address_to_object<ObjectCore>(a)) }
    fun core(a: address): Object<ObjectCore> { object::address_to_object<ObjectCore>(a) }

    fun mint_c(sk: &ed25519::SecretKey, user: &signer, id: vector<u8>, royalty_bps: u64): address {
        let who = signer::address_of(user);
        let msg = studio::mint_message(CANVAS_HASH, CHAIN, who, utf8(id), utf8(b""), utf8(b"Title"),
            utf8(b"Desc"), utf8(URI), false, royalty_bps, 0, 2000);
        let sig = ed25519::signature_to_bytes(&ed25519::sign_arbitrary_bytes(sk, msg));
        studio::mint(user, CANVAS, utf8(id), utf8(b""), utf8(b"Title"), utf8(b"Desc"), utf8(URI),
            false, royalty_bps, 0, 2000, sig);
        *option::borrow(&studio::token_of(utf8(id)))
    }

    fun foreign_nft(artist: &signer, name: vector<u8>, to: address): address {
        if (!object::is_object(collection::create_collection_address(&signer::address_of(artist), &s(b"Other")))) {
            collection::create_unlimited_collection(artist, s(b"d"), s(b"Other"), option::none(), s(b"u"));
        };
        let cref = token::create_named_token(artist, s(b"Other"), s(b"d"), s(name), option::none(), s(b"u"));
        let t = object::object_from_constructor_ref<Token>(&cref);
        object::transfer(artist, t, to);
        object::object_address(&t)
    }

    // =====================================================================
    // R1. Soffitta: un oggetto con la "lapide" (TombStone) torna indietro
    // =====================================================================

    // [TROVATO] object::burn del framework oggi mette solo la lapide (il proprietario non cambia).
    // Poi send_to_attic lo manda a 0xfff...f CON la lapide, e object::unburn (ramo "owner ==
    // BURN_ADDRESS") lo restituisce al proprietario di prima: la soffitta NON è per sempre.
    // Correzione: in send_to_attic `assert!(!object::is_burnt(o), E_...)`.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, artist = @0x777)]
    #[expected_failure(abort_code = 29, location = maison::studio)]   // 19 dic: corretto dopo la revisione, ora rifiutato
    fun found_attic_undone_by_tombstone(fx: &signer, publisher: &signer, user: &signer, artist: &signer) {
        let _sk = key_setup(fx, publisher);
        let t = foreign_nft(artist, b"t", @0x123);
        object::burn(user, core(t));                         // lapide, resta suo
        assert!(owner_of(t) == @0x123, 0);
        studio::send_to_attic(user, vector[t]);
        assert!(owner_of(t) == NOBODY, 1);                   // "in soffitta" (evento SentToAttic emesso)
        object::unburn(user, core(t));
        assert!(owner_of(t) == @0x123, 2);                   // ...ed è tornato
    }

    // [TROVATO] Variante: chi l'aveva PRIMA (Alice) mette la lapide, lo passa a Bob; Bob lo manda in
    // soffitta; Alice se lo riprende. La lapide sopravvive ai trasferimenti.
    #[test(fx = @aptos_framework, publisher = @maison, alice = @0x111, bob = @0x222, artist = @0x777)]
    #[expected_failure(abort_code = 29, location = maison::studio)]   // 19 dic: corretto dopo la revisione, ora rifiutato
    fun found_attic_reclaimed_by_previous_owner(fx: &signer, publisher: &signer, alice: &signer, bob: &signer,
                                               artist: &signer) {
        let _sk = key_setup(fx, publisher);
        let t = foreign_nft(artist, b"t", @0x111);
        object::burn(alice, core(t));
        object::transfer(alice, core(t), @0x222);            // la lapide resta (original_owner = Alice)
        assert!(object::is_burnt(core(t)), 0);
        studio::send_to_attic(bob, vector[t]);
        object::unburn(alice, core(t));
        assert!(owner_of(t) == @0x111, 1);
    }

    // Il cassetto NON ha questo problema: la lapide la mette solo object::burn, che vuole la firma del
    // proprietario diretto (la casa, solo dentro mint, poi 0xfff...f). Nessuno può riprenderlo.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 0x50004, location = aptos_framework::object)]   // ENOT_OBJECT_OWNER
    fun drawer_cannot_get_a_tombstone(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", 250);
        object::burn(publisher, core(studio::drawer_of(s(b"a1"))));
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    fun drawer_is_not_burnt(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", 250);
        let d = core(studio::drawer_of(s(b"a1")));
        assert!(!object::is_burnt(d) && object::owner(d) == NOBODY && !object::ungated_transfer_allowed(d), 0);
    }

    // =====================================================================
    // R2. Soffitta: confini (cosa rifiuta)
    // =====================================================================

    #[test(fx = @aptos_framework, publisher = @maison)]
    #[expected_failure(abort_code = 29, location = maison::studio)]
    fun attic_refuses_the_house(fx: &signer, publisher: &signer) {
        let _sk = key_setup(fx, publisher);
        let house = object::create_object_address(&@maison, b"maison-house");
        assert!(owner_of(house) == @maison, 0);
        studio::send_to_attic(publisher, vector[house]);
    }

    #[test(fx = @aptos_framework, publisher = @maison)]
    #[expected_failure(abort_code = 9, location = maison::studio)]
    fun attic_refuses_the_collection(fx: &signer, publisher: &signer) {
        let _sk = key_setup(fx, publisher);
        let house = object::create_object_address(&@maison, b"maison-house");
        studio::send_to_attic(publisher, vector[collection::create_collection_address(&house, &s(b"Maison.apt"))]);
    }

    // Il proprio conto APT (primary store) non si butta: trasferimento libero spento dal framework.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 29, location = maison::studio)]
    fun attic_refuses_own_apt_primary_store(fx: &signer, publisher: &signer, user: &signer) {
        let _sk = key_setup(fx, publisher);
        fund(@0x123, 100);
        studio::send_to_attic(user, vector[primary_fungible_store::primary_store_address(@0x123, apt())]);
    }

    // Il conto APT del cassetto è del cassetto, non di chi firma.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 9, location = maison::studio)]
    fun attic_refuses_drawer_store(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", 250);
        let drawer = studio::drawer_of(s(b"a1"));
        pay(drawer, 10);
        studio::send_to_attic(publisher, vector[primary_fungible_store::primary_store_address(drawer, apt())]);
    }

    // [TROVATO, informativo] Il rifiuto delle opere vive è solo un aiuto: un'opera dentro una "scatola"
    // propria va in soffitta con la scatola, e da lì non si elimina più (lo spazio del disegno resta).
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    fun found_artwork_inside_box_goes_to_attic(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_c(&sk, user, b"a1", 250);
        let boxx = object::address_from_constructor_ref(&object::create_object(@0x123));
        object::transfer(user, object::address_to_object<Token>(tok), boxx);
        studio::send_to_attic(user, vector[boxx]);
        assert!(owner_of(boxx) == NOBODY && studio::is_artwork(tok), 0);
        assert!(option::is_some(&studio::token_of(s(b"a1"))), 1);
    }

    // [TROVATO, informativo] ...e anche senza il contratto: 0x1::object::transfer verso 0xfff...f
    // funziona per ogni opera (trasferimento libero acceso). Dopo, burn non è più possibile.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 9, location = maison::studio)]
    fun found_artwork_sent_to_nobody_directly_cannot_be_burned(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_c(&sk, user, b"a1", 250);
        object::transfer(user, object::address_to_object<Token>(tok), NOBODY);
        assert!(studio::is_artwork(tok), 0);
        studio::burn(user, tok);
    }

    // Un'opera con la lapide si elimina lo stesso con burn (il comportamento v4 non cambia).
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    fun tombstoned_artwork_can_still_be_burned(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_c(&sk, user, b"a1", 250);
        object::burn(user, core(tok));
        studio::burn(user, tok);
        assert!(!studio::is_artwork(tok) && option::is_some(&studio::burned_token(s(b"a1"))), 0);
    }

    // =====================================================================
    // R3. Diritto di royalty
    // =====================================================================

    // [TROVATO] Il venditore (titolare E proprietario del token) elimina l'opera subito prima che la
    // compera arrivi: il prezzo non è cambiato, quindi buy_right passa e il compratore paga per intero
    // un diritto senza più royalty future. Correzione possibile: buy_right (e list_right) rifiutano le
    // opere eliminate (`table::contains(&house.burned, id)` -> E_BURNED), oppure il compratore passa
    // anche "opera viva attesa". Nota: il proprietario del token può comunque eliminarla DOPO.
    // 19 dic, decisione di progetto: burn toglie la vendita e buy_right rifiuta le opere eliminate (33).
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, buyer = @0x456)]
    #[expected_failure(abort_code = 33, location = maison::studio)]
    fun found_right_bought_after_front_run_burn(fx: &signer, publisher: &signer, user: &signer, buyer: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_c(&sk, user, b"a1", 1000);
        studio::list_right(user, s(b"a1"), 10000000);
        studio::burn(user, tok);                             // davanti alla compera
        fund(@0x456, 10000000);
        studio::buy_right(buyer, s(b"a1"), 10000000);
    }

    // =====================================================================
    // R4. Versamenti al cassetto: prima del conio, per altre strade, altre monete
    // =====================================================================

    // APT mandati con aptos_account::transfer all'indirizzo del cassetto PRIMA del conio (indirizzo
    // prevedibile): il conio non si blocca, e quei soldi si dividono come royalty.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, griefer = @0x666)]
    fun deposit_before_mint_does_not_block_mint(fx: &signer, publisher: &signer, user: &signer, griefer: &signer) {
        let sk = key_setup(fx, publisher);
        fund(@0x666, 1000);
        let drawer = studio::drawer_of(s(b"a1"));
        aptos_account::transfer(griefer, drawer, 100);
        aptos_account::transfer_coins<AptosCoin>(griefer, drawer, 100);
        mint_c(&sk, user, b"a1", 250);
        studio::withdraw_royalties(user, s(b"a1"), apt());
        assert!(bal(@0x123) == 100 && bal(@maison) == 100 && bal(drawer) == 0, 0);
    }

    // [TROVATO, informativo, come in v4] Royalty in un'altra moneta (un fungible asset qualunque, per
    // esempio uno stablecoin) restano nel cassetto per sempre: nessuna funzione le fa uscire.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, issuer = @0x888)]
    #[expected_failure(abort_code = 21, location = maison::studio)]
    fun found_other_asset_royalties_are_locked(fx: &signer, publisher: &signer, user: &signer, issuer: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", 250);
        let drawer = studio::drawer_of(s(b"a1"));
        let cref = object::create_named_object(issuer, b"USD");
        primary_fungible_store::create_primary_store_enabled_fungible_asset(
            &cref, option::none(), s(b"Usd"), s(b"USD"), 6, s(b""), s(b""));
        let mint_ref = fungible_asset::generate_mint_ref(&cref);
        let usd = object::object_from_constructor_ref<Metadata>(&cref);
        primary_fungible_store::mint(&mint_ref, drawer, 1000);
        assert!(primary_fungible_store::balance(drawer, usd) == 1000, 0);
        let (h, m) = studio::royalty_due(s(b"a1"));
        assert!(h == 0 && m == 0, 1);                        // i conti APT non ne risentono
        studio::withdraw_royalties(user, s(b"a1"), usd);
    }

    // =====================================================================
    // R5. Conti: prova "a oracolo" indipendente (ricavata solo dai saldi), con quote 0, 1 e 1000,
    // versamenti da 1 octa, vendite, regali e passaggio di amministrazione. Dopo OGNI operazione
    // che salda, la Maison ha ESATTAMENTE floor(totale × 250 / (250 + bps)); dopo un versamento mai
    // di più. Alla fine i titolari (insieme) hanno esattamente il resto. Niente creato né perso.
    // =====================================================================

    fun next(x: u64): u64 { (x * 1103515245 + 12345) % 2147483648 }

    fun pick(i: u64, a: &signer, b: &signer, c: &signer): &signer {
        if (i == 0) a else if (i == 1) b else c
    }

    fun oracle_run(sk: &ed25519::SecretKey, publisher: &signer, admin2: &signer, a: &signer, b: &signer,
                   c: &signer, id: vector<u8>, bps: u64, seed: u64) {
        mint_c(sk, a, id, bps);
        let drawer = studio::drawer_of(s(id));
        // saldo di partenza di tutti (i conti dei titolari e della Maison sono condivisi fra i giri)
        let base_people = bal(@0x401) + bal(@0x402) + bal(@0x403);
        let base_maison = bal(@maison) + bal(@0x789);
        let dep = 0u64;
        let fees = 0u64;
        let h = 0;
        let handed = studio::admin() == @0x789;
        let x = seed;
        let i = 0;
        while (i < 150) {
            x = next(x);
            if (i == 75 && !handed) {
                studio::offer_admin(publisher, @0x789);
                studio::accept_admin(admin2);
                handed = true;
            };
            let admin = if (handed) admin2 else publisher;
            let holder = pick(h, a, b, c);
            let op = x % 8;
            let settled = true;
            if (op <= 2) {
                let amt = if (op == 0) 1 else if (op == 1) x % 9 + 1 else x % 100000 + 1;
                pay(drawer, amt); dep = dep + amt; settled = false;
            } else if (op == 3) {
                if (bal(drawer) > 0) studio::withdraw_royalties(holder, s(id), apt());
            } else if (op == 4) {
                let (_, m) = studio::royalty_due(s(id));
                if (m > 0) studio::withdraw_maison_royalties(admin, s(id));
            } else {
                // 19 dic: niente più regali, il diritto cambia titolare solo vendendolo (da 0,1 APT)
                let to = (h + 1 + x % 2) % 3;
                let price = 10000000 + x % 3000;
                studio::list_right(holder, s(id), price);
                studio::buy_right(pick(to, a, b, c), s(id), price);
                fees = fees + price / 100;
                h = to;
            };
            let maison_got = bal(@maison) + bal(@0x789) - base_maison - fees;
            let cap = (((dep as u128) * 250 / ((250 + bps) as u128)) as u64);
            if (settled) assert!(maison_got == cap, 300) else assert!(maison_got <= cap, 301);
            // fra le persone circola solo il prezzo delle vendite (meno l'1%) e le royalty
            assert!(bal(@0x401) + bal(@0x402) + bal(@0x403) + fees + maison_got + bal(drawer)
                    == base_people + dep, 302);
            i = i + 1;
        };
        if (bal(drawer) > 0) studio::withdraw_royalties(pick(h, a, b, c), s(id), apt());
        let cap = (((dep as u128) * 250 / ((250 + bps) as u128)) as u64);
        assert!(bal(@maison) + bal(@0x789) - base_maison - fees == cap, 303);
        assert!(bal(@0x401) + bal(@0x402) + bal(@0x403) + fees == base_people + (dep - cap), 304);
        assert!(bal(drawer) == 0, 305);
    }

    #[test(fx = @aptos_framework, publisher = @maison, admin2 = @0x789, a = @0x401, b = @0x402, c = @0x403)]
    fun oracle_bps_0_1_1000(fx: &signer, publisher: &signer, admin2: &signer, a: &signer, b: &signer, c: &signer) {
        let sk = key_setup(fx, publisher);
        account::create_account_for_test(@0x789);
        fund(@0x401, 100000000000); fund(@0x402, 100000000000); fund(@0x403, 100000000000);
        oracle_run(&sk, publisher, admin2, a, b, c, b"o1", 1, 5);
        oracle_run(&sk, publisher, admin2, a, b, c, b"o0", 0, 9);
        oracle_run(&sk, publisher, admin2, a, b, c, b"o1000", 1000, 77);
        oracle_run(&sk, publisher, admin2, a, b, c, b"o333", 333, 123);
    }
}
