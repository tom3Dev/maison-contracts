// Audit indipendente di maison::studio versione 2 (10-11 dic 2026), prima della pubblicazione in mainnet.
// Allineato al sorgente del commit 2c4831e (11 dic): l'eliminazione la fa solo il proprietario.
// Chi ha scritto questi test NON ha scritto il contratto. Ogni test è una prova:
//   - "riesce" (senza expected_failure)  = il comportamento descritto esiste davvero (da conoscere o da correggere);
//   - expected_failure                   = l'attacco è stato provato ed è fallito, con il codice e il modulo indicati.
// Le sigle [M-1], [L-1], [I-2], [OK-2]... sono le voci del rapporto dell'audit (consegnato come testo, non come file).
// Sorgenti e test esistenti non sono stati toccati.
//
// AGGIORNATO l'11 dic dopo i tre rinforzi approvati dal progetto (fatti da chi ha scritto il contratto):
//   - L-1 chiuso: una commissione conia UNA sola opera (errore 19)        -> b01 ora dimostra il rifiuto;
//   - L-2 e L-3 chiusi: withdraw_royalties accetta solo APT (errore 21)   -> a05-a16 ora dimostrano il rifiuto,
//     a24 è rifatto in APT;
//   - guardiano di pausa (M-1): i suoi test sono in v2_tests.move, sezione F.
// I test che hanno cambiato esito sono stati rinominati; gli altri sono rimasti come li ha scritti l'audit.

// Una moneta ostile: un fungible asset "dispatchable" i cui ganci (prelievo, deposito, saldo) sono codice
// dell'attaccante. Al tempo dell'audit withdraw_royalties accettava qualunque moneta e questi ganci giravano
// DENTRO il ritiro; dall'11 dic accetta solo APT e questa moneta viene rifiutata prima di ogni gancio.
#[test_only]
module maison::audit_evil_fa {
    use std::option;
    use std::string::{utf8, String};
    use aptos_framework::dispatchable_fungible_asset;
    use aptos_framework::function_info;
    use aptos_framework::fungible_asset::{Self, FungibleAsset, Metadata, MintRef, RawBalanceRef, TransferRef};
    use aptos_framework::object::{Self, ExtendRef, Object};
    use aptos_framework::primary_fungible_store;
    use maison::studio;

    // mode: 0 = ganci innocui; 1 = rientra in studio dal gancio di prelievo; 2 = dal gancio del saldo;
    //       3 = dal gancio di deposito; 4 = mente sul saldo (fake) e al prelievo conia dal nulla
    struct Evil has key {
        mint: MintRef,
        raw: RawBalanceRef,
        puppet: ExtendRef,                 // un signer qualunque, dell'attaccante
        mode: u8,
        target: String,                    // l'opera di cui provare a svuotare il cassetto
        fake: u64,
        calls: u64,
    }

    public fun create(publisher: &signer, mode: u8, target: vector<u8>, fake: u64): Object<Metadata> {
        let cref = object::create_named_object(publisher, b"evil-fa");
        primary_fungible_store::create_primary_store_enabled_fungible_asset(
            &cref, option::none(), utf8(b"USD Coin"), utf8(b"USDC"), 6, utf8(b""), utf8(b""));
        let w = function_info::new_function_info(publisher, utf8(b"audit_evil_fa"), utf8(b"withdraw"));
        let d = function_info::new_function_info(publisher, utf8(b"audit_evil_fa"), utf8(b"deposit"));
        let b = function_info::new_function_info(publisher, utf8(b"audit_evil_fa"), utf8(b"derived_balance"));
        dispatchable_fungible_asset::register_dispatch_functions(
            &cref, option::some(w), option::some(d), option::some(b));
        let puppet = object::create_object(@0xbad);
        move_to(publisher, Evil {
            mint: fungible_asset::generate_mint_ref(&cref),
            raw: fungible_asset::generate_raw_balance_ref(&cref),
            puppet: object::generate_extend_ref(&puppet),
            mode, target: utf8(target), fake, calls: 0,
        });
        object::object_from_constructor_ref<Metadata>(&cref)
    }

    public fun mint_to(addr: address, amount: u64) acquires Evil {
        primary_fungible_store::mint(&borrow_global<Evil>(@maison).mint, addr, amount);
    }

    public fun calls(): u64 acquires Evil { borrow_global<Evil>(@maison).calls }

    // Il gancio prova a chiamare di nuovo studio::withdraw_royalties, stavolta sugli APT del cassetto.
    fun reenter(e: &Evil) {
        let puppet = object::generate_signer_for_extending(&e.puppet);
        studio::withdraw_royalties(&puppet, e.target, object::address_to_object<Metadata>(@0xa));
    }

    public fun withdraw<T: key>(store: Object<T>, amount: u64, transfer_ref: &TransferRef): FungibleAsset acquires Evil {
        let e = borrow_global_mut<Evil>(@maison);
        e.calls = e.calls + 1;
        if (e.mode == 1) reenter(e);
        if (e.mode == 4) return fungible_asset::mint(&e.mint, amount);
        fungible_asset::withdraw_with_ref(transfer_ref, store, amount)
    }

    public fun deposit<T: key>(store: Object<T>, fa: FungibleAsset, transfer_ref: &TransferRef) acquires Evil {
        let e = borrow_global_mut<Evil>(@maison);
        e.calls = e.calls + 1;
        if (e.mode == 3) reenter(e);
        fungible_asset::deposit_with_ref(transfer_ref, store, fa)
    }

    public fun derived_balance<T: key>(store: Object<T>): u64 acquires Evil {
        let e = borrow_global<Evil>(@maison);
        if (e.mode == 2) reenter(e);
        if (e.mode == 4) return e.fake;
        fungible_asset::balance_with_ref(&e.raw, store)
    }
}

#[test_only]
module maison::audit_tests {

    // Disegno di prova (mint.TEST_CANVAS = 0x01 + zlib(SVG)) e il suo sha3-256.
    const CANVAS: vector<u8> = x"0178da1d8b4b0ac0200c05af12720093fe36455df42a22add01f2ac6debeb5f0606098a75359a11efb990c6e39df3391882819d41557ea9999be02a1042fcb550d3230746d68b50bd1ed1edca72704f7fc88064724abdbcfbe93981bde";
    const CANVAS_HASH: vector<u8> = x"8eb0314ecf609db2ffbc79b2a046c287d00c12b68abda825555f71802e1ad1f1";
    use std::features;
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
    use aptos_framework::fungible_asset::{Self, Metadata, MintRef, TransferRef};
    use aptos_framework::object::{Self, Object};
    use aptos_framework::primary_fungible_store;
    use aptos_framework::timestamp;
    use aptos_token_objects::token::{Self, Token};
    use maison::audit_evil_fa;
    use maison::studio;

    const CHAIN: u8 = 4;
    const URI: vector<u8> = b"https://maisonapt.app/m";
    const NOBODY: address = @0xffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff;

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

    // Un marketplace paga la royalty (in APT) a un indirizzo.
    fun pay(to: address, amount: u64) {
        primary_fungible_store::deposit(to, aptos_coin::mint_apt_fa_for_test(amount));
    }

    fun bal(addr: address): u64 { coin::balance<AptosCoin>(addr) }
    fun apt(): Object<Metadata> { object::address_to_object<Metadata>(@0xa) }
    fun s(b: vector<u8>): String { utf8(b) }
    fun obj(a: address): Object<Token> { object::address_to_object<Token>(a) }
    fun core(a: address): Object<object::ObjectCore> { object::address_to_object<object::ObjectCore>(a) }
    fun house(): address { object::create_object_address(&@maison, b"maison-house") }

    fun sign(sk: &ed25519::SecretKey, msg: vector<u8>): vector<u8> {
        ed25519::signature_to_bytes(&ed25519::sign_arbitrary_bytes(sk, msg))
    }

    fun start_c(sk: &ed25519::SecretKey, user: &signer, id: vector<u8>, fee: u64) {
        let msg = studio::start_message(CHAIN, signer::address_of(user), utf8(id), fee, 2000);
        studio::start_work(user, utf8(id), fee, 2000, sign(sk, msg));
    }

    fun mint_c(sk: &ed25519::SecretKey, user: &signer, id: vector<u8>, commission: vector<u8>,
               editable: bool, royalty_bps: u64, fee: u64): address {
        let msg = studio::mint_message(CANVAS_HASH, CHAIN, signer::address_of(user), utf8(id), utf8(commission), utf8(b"Title"),
            utf8(b"Desc"), utf8(URI), editable, royalty_bps, fee, 2000);
        studio::mint(user, CANVAS, utf8(id), utf8(commission), utf8(b"Title"), utf8(b"Desc"), utf8(URI),
            editable, royalty_bps, fee, 2000, sign(sk, msg));
        *option::borrow(&studio::token_of(utf8(id)))
    }

    fun handover(publisher: &signer, admin2: &signer) {
        studio::offer_admin(publisher, signer::address_of(admin2));
        studio::accept_admin(admin2);
    }

    // true = ganci chiamati come "function value" (meccanismo nuovo), false = dispatch nativo (vecchio).
    fun dispatch_mode(fx: &signer, function_values: bool) {
        let flags = vector[features::get_function_value_dispatch_feature(), features::get_function_reflection_feature()];
        if (function_values) features::change_feature_flags_for_testing(fx, flags, vector[])
        else features::change_feature_flags_for_testing(fx, vector[], flags);
        assert!(features::is_function_value_dispatch_enabled() == function_values, 999);
    }

    // Una moneta normale con un emittente che può congelare i conti (come USDT/USDC: lista nera).
    struct Usdx has key { mint: MintRef, transfer: TransferRef }

    fun usdx(issuer: &signer): Object<Metadata> {
        let cref = object::create_named_object(issuer, b"usdx");
        primary_fungible_store::create_primary_store_enabled_fungible_asset(
            &cref, option::none(), utf8(b"USD X"), utf8(b"USDX"), 6, utf8(b""), utf8(b""));
        move_to(issuer, Usdx {
            mint: fungible_asset::generate_mint_ref(&cref),
            transfer: fungible_asset::generate_transfer_ref(&cref),
        });
        object::object_from_constructor_ref<Metadata>(&cref)
    }

    fun usdx_pay(issuer: address, to: address, amount: u64) acquires Usdx {
        primary_fungible_store::mint(&borrow_global<Usdx>(issuer).mint, to, amount);
    }

    fun usdx_blacklist(issuer: address, who: address, frozen: bool) acquires Usdx {
        primary_fungible_store::set_frozen_flag(&borrow_global<Usdx>(issuer).transfer, who, frozen);
    }

    // =====================================================================
    // A. Il cassetto delle royalty
    // =====================================================================

    // [OK-1] Il cassetto appartiene all'indirizzo "degli oggetti bruciati" (0xfff…f). Il framework ha un caso
    // speciale per quell'indirizzo: object::unburn restituisce l'oggetto a chi ha lasciato la "lapide"
    // (TombStone), ANCHE se i trasferimenti sono disattivati. La lapide la può mettere solo il proprietario
    // diretto: chi ha pubblicato (proprietario della Casa) non ci riesce...
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 0x50004, location = aptos_framework::object)]
    fun a01_drawer_cannot_be_tombstoned_by_publisher(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", b"", false, 250, 0);
        object::burn(publisher, core(studio::drawer_of(s(b"a1"))));
    }

    // ...e nemmeno il creatore.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 0x50004, location = aptos_framework::object)]
    fun a02_drawer_cannot_be_tombstoned_by_creator(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", b"", false, 250, 0);
        object::burn(user, core(studio::drawer_of(s(b"a1"))));
    }

    // Senza lapide, unburn non parte: nessuno si porta il cassetto (e i suoi fondi) nel wallet.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, thief = @0x456)]
    #[expected_failure(abort_code = 0x10008, location = aptos_framework::object)]
    fun a03_drawer_cannot_be_unburned_into_a_wallet(fx: &signer, publisher: &signer, user: &signer, thief: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", b"", false, 250, 0);
        let drawer = core(studio::drawer_of(s(b"a1")));
        pay(studio::drawer_of(s(b"a1")), 1000);
        assert!(object::owner(drawer) == NOBODY && !object::ungated_transfer_allowed(drawer), 0);
        object::unburn(thief, drawer);
    }

    // [OK-1] Chi ha pubblicato PUÒ mettere una lapide sulla Casa (ne è il proprietario diretto): non cambia
    // niente. La Casa non si sposta, il conio continua, i cassetti nuovi restano di nessuno.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    fun a04_tombstone_on_house_changes_nothing(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        let h = core(house());
        object::burn(publisher, h);
        assert!(object::is_burnt(h) && object::owner(h) == @maison && !object::ungated_transfer_allowed(h), 0);
        let tok = mint_c(&sk, user, b"a1", b"", true, 250, 0);
        assert!(object::owner(obj(tok)) == @0x123, 1);
        assert!(object::owner(core(studio::drawer_of(s(b"a1")))) == NOBODY, 2);
        pay(studio::drawer_of(s(b"a1")), 100);
        studio::withdraw_royalties(user, s(b"a1"), apt());
        assert!(bal(@maison) == 50 && bal(@0x123) == 50, 3);
        object::unburn(publisher, h);
        assert!(!object::is_burnt(h) && object::owner(h) == @maison, 4);
    }

    // [OK-2] Moneta ostile: i suoi ganci proverebbero a rientrare nel contratto per far uscire gli APT del
    // cassetto. Al tempo dell'audit giravano dentro withdraw_royalties e li fermava la macchina virtuale
    // (errore 4037). Dall'11 dic il contratto rifiuta la moneta PRIMA di toccarla (errore 21, solo APT):
    // nessun gancio gira più, con tutti e due i meccanismi di chiamata e per tutti e tre i ganci.
    fun reenter_case(fx: &signer, publisher: &signer, user: &signer, mode: u8, function_values: bool) {
        let sk = key_setup(fx, publisher);
        dispatch_mode(fx, function_values);
        mint_c(&sk, user, b"a1", b"", false, 250, 0);
        let drawer = studio::drawer_of(s(b"a1"));
        pay(drawer, 1000);
        let evil = audit_evil_fa::create(publisher, mode, b"a1", 0);
        audit_evil_fa::mint_to(drawer, 500);
        studio::withdraw_royalties(user, s(b"a1"), evil);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 21, location = maison::studio)]
    fun a05_hostile_asset_with_withdraw_hook_refused_native(fx: &signer, publisher: &signer, user: &signer) {
        reenter_case(fx, publisher, user, 1, false);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 21, location = maison::studio)]
    fun a06_hostile_asset_with_withdraw_hook_refused_function_values(fx: &signer, publisher: &signer, user: &signer) {
        reenter_case(fx, publisher, user, 1, true);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 21, location = maison::studio)]
    fun a07_hostile_asset_with_balance_hook_refused_native(fx: &signer, publisher: &signer, user: &signer) {
        reenter_case(fx, publisher, user, 2, false);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 21, location = maison::studio)]
    fun a08_hostile_asset_with_balance_hook_refused_function_values(fx: &signer, publisher: &signer, user: &signer) {
        reenter_case(fx, publisher, user, 2, true);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 21, location = maison::studio)]
    fun a09_hostile_asset_with_deposit_hook_refused_native(fx: &signer, publisher: &signer, user: &signer) {
        reenter_case(fx, publisher, user, 3, false);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 21, location = maison::studio)]
    fun a10_hostile_asset_with_deposit_hook_refused_function_values(fx: &signer, publisher: &signer, user: &signer) {
        reenter_case(fx, publisher, user, 3, true);
    }

    // [OK-2] Ganci ostili ma senza rientro: al tempo dell'audit giravano e spostavano solo la LORO moneta.
    // Dall'11 dic la moneta è rifiutata (errore 21) e nessun gancio gira; gli APT del cassetto si ritirano
    // come sempre (seconda metà: a11b).
    fun hostile_but_harmless(fx: &signer, publisher: &signer, user: &signer, function_values: bool) {
        let sk = key_setup(fx, publisher);
        dispatch_mode(fx, function_values);
        mint_c(&sk, user, b"a1", b"", false, 250, 0);
        let drawer = studio::drawer_of(s(b"a1"));
        pay(drawer, 1000);
        let evil = audit_evil_fa::create(publisher, 0, b"a1", 0);
        audit_evil_fa::mint_to(drawer, 500);
        studio::withdraw_royalties(user, s(b"a1"), evil);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 21, location = maison::studio)]
    fun a11_hostile_asset_refused_native(fx: &signer, publisher: &signer, user: &signer) {
        hostile_but_harmless(fx, publisher, user, false);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 21, location = maison::studio)]
    fun a12_hostile_asset_refused_function_values(fx: &signer, publisher: &signer, user: &signer) {
        hostile_but_harmless(fx, publisher, user, true);
    }

    // La moneta ostile ferma nel cassetto non disturba gli APT: nessun gancio è mai stato chiamato.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    fun a11b_hostile_asset_in_drawer_does_not_disturb_apt(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        dispatch_mode(fx, false);
        mint_c(&sk, user, b"a1", b"", false, 250, 0);
        let drawer = studio::drawer_of(s(b"a1"));
        pay(drawer, 1000);
        let _evil = audit_evil_fa::create(publisher, 1, b"a1", 0);
        audit_evil_fa::mint_to(drawer, 500);
        studio::withdraw_royalties(user, s(b"a1"), apt());
        assert!(audit_evil_fa::calls() == 0, 0);
        assert!(bal(drawer) == 0 && bal(@maison) == 500 && bal(@0x123) == 500, 1);
    }

    // [L-3] CHIUSO l'11 dic. Al tempo dell'audit chiunque faceva emettere al contratto un evento
    // RoyaltyWithdrawn con cifre inventate, usando una moneta finta chiamata "USD Coin"/"USDC" con saldo e
    // prelievo truccati. Ora la moneta è rifiutata (errore 21): l'evento esiste solo per APT veri.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, anyone = @0x456)]
    #[expected_failure(abort_code = 21, location = maison::studio)]
    fun a13_fake_asset_cannot_forge_royalty_event(fx: &signer, publisher: &signer, user: &signer, anyone: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", b"", false, 250, 0);
        let drawer = studio::drawer_of(s(b"a1"));
        pay(drawer, 1000);
        let evil = audit_evil_fa::create(publisher, 4, b"a1", 1000000000000);
        audit_evil_fa::mint_to(drawer, 1);
        assert!(fungible_asset::name(evil) == utf8(b"USD Coin") && fungible_asset::symbol(evil) == utf8(b"USDC"), 1);
        studio::withdraw_royalties(anyone, s(b"a1"), evil);
    }

    // [L-2] CHIUSO l'11 dic. Al tempo dell'audit il ritiro pagava Maison e creatore nella stessa chiamata in
    // QUALUNQUE moneta: con una moneta a lista nera (come USDT/USDC) bastava congelare uno dei due per
    // bloccare anche la parte dell'altro. Ora quelle monete non si ritirano affatto (errore 21): restano nel
    // cassetto, ferme (da sapere: una royalty pagata in una moneta diversa da APT non è recuperabile), e
    // nessuno può più usare il congelamento per bloccare l'altro. Con gli APT il blocco non esiste (a17).
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, issuer = @0x777)]
    #[expected_failure(abort_code = 21, location = maison::studio)]
    fun a14_blacklist_asset_refused_with_frozen_creator(fx: &signer, publisher: &signer, user: &signer, issuer: &signer)
    acquires Usdx {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", b"", false, 250, 0);
        let usd = usdx(issuer);
        usdx_pay(@0x777, studio::drawer_of(s(b"a1")), 1000);
        usdx_blacklist(@0x777, @0x123, true);
        studio::withdraw_royalties(publisher, s(b"a1"), usd);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, issuer = @0x777)]
    #[expected_failure(abort_code = 21, location = maison::studio)]
    fun a15_blacklist_asset_refused_with_frozen_admin(fx: &signer, publisher: &signer, user: &signer, issuer: &signer)
    acquires Usdx {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", b"", false, 250, 0);
        let usd = usdx(issuer);
        usdx_pay(@0x777, studio::drawer_of(s(b"a1")), 1000);
        usdx_blacklist(@0x777, @maison, true);
        studio::withdraw_royalties(user, s(b"a1"), usd);
    }

    // Anche senza nessun conto congelato: una moneta diversa da APT non si ritira, e resta nel cassetto.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, issuer = @0x777, admin2 = @0x789)]
    #[expected_failure(abort_code = 21, location = maison::studio)]
    fun a16_non_apt_asset_refused_even_when_nobody_is_frozen(fx: &signer, publisher: &signer, user: &signer,
                                                             issuer: &signer, admin2: &signer) acquires Usdx {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", b"", false, 250, 0);
        let usd = usdx(issuer);
        usdx_pay(@0x777, studio::drawer_of(s(b"a1")), 1000);
        handover(publisher, admin2);
        studio::withdraw_royalties(user, s(b"a1"), usd);
    }

    // [OK-3] Con gli APT questo blocco non esiste: nessuno può congelare un conto in APT, e una "lapide"
    // messa dal creatore sul proprio deposito non ferma l'arrivo dei fondi.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    fun a17_creator_cannot_block_apt_with_tombstone_on_own_store(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        fund(@0x123, 1);
        mint_c(&sk, user, b"a1", b"", false, 250, 0);
        let store = primary_fungible_store::primary_store(@0x123, apt());
        object::burn(user, store);
        assert!(object::is_burnt(store), 0);
        pay(studio::drawer_of(s(b"a1")), 1000);
        studio::withdraw_royalties(user, s(b"a1"), apt());   // v5: solo il titolare
        assert!(bal(@maison) == 500 && bal(@0x123) == 501, 1);
    }

    // [I-2] RIESCE: withdraw_royalties guarda solo il deposito PRINCIPALE del cassetto. Fondi messi in un
    // deposito secondario intestato al cassetto non escono più (errore 18, per sempre).
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 18, location = maison::studio)]
    fun a18_funds_in_secondary_store_of_drawer_are_stuck(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", b"", false, 250, 0);
        let drawer = studio::drawer_of(s(b"a1"));
        let coins = aptos_coin::mint_apt_fa_for_test(1000);   // (nei test crea anche la moneta APT)
        let cref = object::create_object(drawer);
        let store = fungible_asset::create_store(&cref, apt());
        fungible_asset::deposit(store, coins);
        assert!(fungible_asset::balance(store) == 1000 && object::owner(store) == drawer, 0);
        studio::withdraw_royalties(user, s(b"a1"), apt());
    }

    // [I-2] RIESCE: un'opera (o qualunque oggetto) mandata all'indirizzo di un cassetto non torna più
    // indietro: il cassetto non è di nessuno e non firma niente. Da quando l'eliminazione la fa solo il
    // proprietario diretto (11 dic) non la toglie più nessuno: resta lì per sempre, viva nella collezione.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 0x50003, location = aptos_framework::object)]
    fun a19_token_sent_to_a_drawer_is_stuck(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_c(&sk, user, b"a1", b"", false, 250, 0);
        object::transfer(user, obj(tok), studio::drawer_of(s(b"a1")));
        assert!(object::owner(obj(tok)) == studio::drawer_of(s(b"a1")), 0);   // l'invio è riuscito
        object::transfer(user, obj(tok), @0x123);                            // il ritorno no
    }

    // ...e nemmeno si elimina: chi l'ha mandata non è più il proprietario diretto (errore 9).
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 9, location = maison::studio)]
    fun a19b_token_sent_to_a_drawer_cannot_be_burned(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_c(&sk, user, b"a1", b"", false, 250, 0);
        object::transfer(user, obj(tok), studio::drawer_of(s(b"a1")));
        studio::burn(user, tok);
    }

    // [I-3] CHIUSO in v5 (il test resta col suo nome, ora dimostra il contrario): nella versione 4
    // l'arrotondamento di OGNI ritiro andava al creatore e, ritirando a pezzi da 4 unità, alla Maison non
    // arrivava niente (50 ritiri: 0 invece di 40). Dalla versione 5 i conti sono cumulativi: l'arrotondamento
    // va al titolare una volta sola sul totale, e a pezzi o in un colpo solo la Maison riceve lo stesso.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    fun a20_dust_withdrawals_give_maison_nothing(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", b"", false, 1000, 0);       // 250 : 1000 -> un quinto alla Maison
        let drawer = studio::drawer_of(s(b"a1"));
        let i = 0;
        while (i < 50) {
            pay(drawer, 4);
            studio::withdraw_royalties(user, s(b"a1"), apt());
            i = i + 1;
        };
        assert!(bal(@maison) == 40 && bal(@0x123) == 160, 0);
        pay(drawer, 200);                                    // la stessa cifra in un ritiro solo
        studio::withdraw_royalties(user, s(b"a1"), apt());
        assert!(bal(@maison) == 80 && bal(@0x123) == 320, 1);
    }

    // [I-2] RIESCE: chi ha PUBBLICATO il contratto resta per sempre il proprietario della Casa. Dopo aver
    // ceduto l'amministrazione può ancora prelevare qualunque moneta finita per errore all'indirizzo della
    // Casa (proprietà indiretta: publisher -> Casa -> deposito)...
    #[test(fx = @aptos_framework, publisher = @maison, admin2 = @0x789)]
    fun a21_publisher_can_pull_funds_sent_to_house_after_handover(fx: &signer, publisher: &signer, admin2: &signer) {
        let _sk = key_setup(fx, publisher);
        handover(publisher, admin2);
        pay(house(), 500);
        let store = primary_fungible_store::primary_store(house(), apt());
        fungible_asset::transfer(publisher, store,
            primary_fungible_store::ensure_primary_store_exists(@maison, apt()), 500);
        assert!(bal(@maison) == 500 && bal(house()) == 0 && studio::admin() == @0x789, 0);
    }

    // ...mentre il nuovo amministratore no.
    #[test(fx = @aptos_framework, publisher = @maison, admin2 = @0x789)]
    #[expected_failure(abort_code = 0x50008, location = aptos_framework::fungible_asset)]
    fun a22_new_admin_cannot_pull_funds_sent_to_house(fx: &signer, publisher: &signer, admin2: &signer) {
        let _sk = key_setup(fx, publisher);
        handover(publisher, admin2);
        pay(house(), 500);
        let store = primary_fungible_store::primary_store(house(), apt());
        fungible_asset::transfer(admin2, store,
            primary_fungible_store::ensure_primary_store_exists(@0x789, apt()), 500);
    }

    // [OK-4] Tutte le strade con cui un marketplace può pagare in APT arrivano nel deposito che
    // withdraw_royalties svuota (oltre alle tre già provate in v2_tests).
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, market = @0x456)]
    fun a23_more_apt_payment_paths_reach_the_drawer(fx: &signer, publisher: &signer, user: &signer, market: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", b"", false, 250, 0);
        let drawer = studio::drawer_of(s(b"a1"));
        fund(@0x456, 1000);
        aptos_account::transfer_coins<AptosCoin>(market, drawer, 100);
        aptos_account::batch_transfer(market, vector[drawer], vector[100]);
        aptos_account::transfer_fungible_assets(market, apt(), drawer, 100);
        coin::deposit(drawer, coin::withdraw<AptosCoin>(market, 100));
        aptos_account::deposit_coins(drawer, coin::withdraw<AptosCoin>(market, 100));
        assert!(primary_fungible_store::balance(drawer, apt()) == 500, 0);
        studio::withdraw_royalties(user, s(b"a1"), apt());   // v5: solo il titolare
        assert!(bal(@maison) == 250 && bal(@0x123) == 250 && bal(drawer) == 0, 1);
    }

    // [OK-9] Nessun overflow: un cassetto con il massimo che un u64 può contenere si divide senza errori
    // (il conto è fatto a 128 bit) e le due parti sommate danno il totale, all'unità.
    // (Rifatto in APT l'11 dic: le altre monete non si ritirano più.)
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    fun a24_withdraw_handles_u64_max_balance(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", b"", false, 1000, 0);       // 250 : 1000 -> un quinto alla Maison
        let drawer = studio::drawer_of(s(b"a1"));
        pay(drawer, 18446744073709551615);
        studio::withdraw_royalties(user, s(b"a1"), apt());
        assert!(bal(@maison) == 3689348814741910323, 0);
        assert!(bal(@0x123) == 14757395258967641292, 1);
        assert!(bal(drawer) == 0, 2);
    }

    // =====================================================================
    // B. Commissioni
    // =====================================================================

    // [L-1] CHIUSO l'11 dic. Al tempo dell'audit con un solo inizio lavoro pagato si coniavano più opere,
    // anche dopo aver eliminato la prima. Ora una commissione conia UNA sola opera (errore 19), anche se
    // quell'opera è stata eliminata: un pagamento, un'opera.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 19, location = maison::studio)]
    fun b01_one_start_fee_buys_one_mint_only(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        fund(@0x123, 1000);
        start_c(&sk, user, b"w-1", 250);
        mint_c(&sk, user, b"a1", b"w-1", false, 0, 0);
        mint_c(&sk, user, b"a2", b"w-1", false, 0, 0);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 19, location = maison::studio)]
    fun b01b_one_start_fee_buys_one_mint_only_even_after_burn(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        fund(@0x123, 1000);
        start_c(&sk, user, b"w-1", 250);
        let t1 = mint_c(&sk, user, b"a1", b"w-1", false, 0, 0);
        studio::burn(user, t1);
        mint_c(&sk, user, b"a2", b"w-1", false, 0, 0);
    }

    // [L-1, resta vero] RIESCE: "una commissione rimborsata non si conia" vale per l'ID della commissione, non per
    // l'opera. La stessa opera si conia lo stesso se il sito firma con un'altra commissione o con nessuna:
    // il legame opera <-> commissione esiste solo nella firma del sito.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    fun b02_refunded_commission_does_not_bind_the_artwork(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        fund(@0x123, 1000);
        start_c(&sk, user, b"w-1", 250);
        studio::refund(publisher, s(b"w-1"));
        assert!(bal(@0x123) == 1000 && studio::work_refunded(s(b"w-1")), 0);
        let tok = mint_c(&sk, user, b"a1", b"", false, 0, 0);
        assert!(object::owner(obj(tok)) == @0x123, 1);
    }

    // [M-1] Chiave del sito rubata. Gli id delle opere sono un registro unico "chi arriva prima": al ladro
    // basta la chiave per coniare per sé, gratis e senza commissione, l'opera che un cliente ha pagato e non
    // ancora coniato (gli id sono pubblici nella galleria), con l'immagine che vuole.
    fun stolen_key_mints_customers_artwork(stolen: &ed25519::SecretKey, user: &signer, thief: &signer): address {
        fund(@0x123, 1000);
        start_c(stolen, user, b"w-1", 250);                  // il cliente paga l'inizio lavoro
        let evil_uri = b"https://evil.example/x";
        let msg = studio::mint_message(CANVAS_HASH, CHAIN, @0x456, s(b"a1"), s(b""), s(b"Fake"), s(b""), s(evil_uri),
            false, 1000, 0, 2000);
        studio::mint(thief, CANVAS, s(b"a1"), s(b""), s(b"Fake"), s(b""), s(evil_uri), false, 1000, 0, 2000,
            sign(stolen, msg));
        *option::borrow(&studio::token_of(s(b"a1")))
    }

    // La Maison reagisce come può: pausa, chiave nuova, riapertura.
    fun rotate_site_key(publisher: &signer): ed25519::SecretKey {
        studio::set_paused(publisher, true);
        let (sk2, pk2) = ed25519::generate_keys();
        studio::set_signer_key(publisher, ed25519::validated_public_key_to_bytes(&pk2));
        studio::set_paused(publisher, false);
        sk2
    }

    // [M-1] RIESCE (per il ladro): quell'id è perso per sempre. Qui il ladro elimina il falso: l'id passa a
    // "eliminato" e il cliente, anche con una firma nuova e valida per la SUA opera e la SUA commissione,
    // riceve l'errore 16. (Se il ladro il falso se lo tiene, l'errore è il 4: vedi il test dopo.)
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, thief = @0x456)]
    #[expected_failure(abort_code = 16, location = maison::studio)]
    fun b03_stolen_site_key_takes_a_paid_artwork_id_forever(fx: &signer, publisher: &signer, user: &signer,
                                                            thief: &signer) {
        let stolen = key_setup(fx, publisher);
        let fake = stolen_key_mints_customers_artwork(&stolen, user, thief);
        studio::burn(thief, fake);
        let sk2 = rotate_site_key(publisher);
        assert!(bal(@maison) == 250 && bal(@0x456) == 0, 0); // il ladro non ha pagato niente
        assert!(studio::work_paid(s(b"w-1")) == option::some(@0x123), 1);
        mint_c(&sk2, user, b"a1", b"w-1", false, 0, 0);
    }

    // [M-1] Dove sta il danno che resta. Il cliente NON perde né il denaro né l'opera: la sua commissione è
    // ancora "pagata" e il sito può riproporgli la stessa opera con un id nuovo (qui "a1-bis"). Quello che
    // non si rimedia è nella collezione: il falso del ladro è un'opera Maison.apt come le altre (stessa
    // collezione, immagine scelta da lui, royalty al massimo) e nessuno, tranne lui, la può togliere
    // (admin_cannot_burn_* in v2_tests). Quanti ne vuole: signing_key_holder_mints_without_start_and_
    // without_limit in attack_tests.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, thief = @0x456)]
    fun b04_after_stolen_key_customer_remints_under_new_id_but_fake_stays(fx: &signer, publisher: &signer,
                                                                          user: &signer, thief: &signer) {
        let stolen = key_setup(fx, publisher);
        let fake = stolen_key_mints_customers_artwork(&stolen, user, thief);   // il ladro se lo tiene
        let sk2 = rotate_site_key(publisher);
        let real = mint_c(&sk2, user, b"a1-bis", b"w-1", false, 0, 0);
        assert!(object::owner(obj(real)) == @0x123, 0);
        let (_, _, state) = studio::commission_info(s(b"w-1"));
        assert!(state == 1, 1);
        // il falso: vivo, del ladro, nella stessa collezione dell'opera vera, con la sua immagine
        assert!(studio::is_artwork(fake) && object::owner(obj(fake)) == @0x456, 2);
        assert!(token::collection_object(obj(fake)) == token::collection_object(obj(real)), 3);
        assert!(token::uri(obj(fake)) == utf8(b"https://evil.example/x"), 4);
        assert!(studio::token_of(s(b"a1")) == option::some(fake), 5);
        assert!(bal(@maison) == 250 && bal(@0x456) == 0, 6); // il ladro non ha pagato niente
    }

    // =====================================================================
    // C. Eliminazione di un conio
    // =====================================================================

    // [I-4] RIESCE: "l'eliminazione toglie tutto" non è esatto. Se il proprietario aveva messo una lapide
    // sul token (object::burn del framework), dopo studio::burn la lapide resta a quell'indirizzo.
    // Innocuo: l'oggetto non esiste più e l'indirizzo non si può riusare.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    fun c01_tombstone_survives_studio_burn(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_c(&sk, user, b"a1", b"", true, 250, 0);
        let handle = obj(tok);
        object::burn(user, handle);
        studio::burn(user, tok);
        assert!(!object::is_object(tok) && !studio::is_artwork(tok), 0);
        assert!(object::is_burnt(handle), 1);
    }

    // [I-2] Finché il token vive, il suo proprietario può prelevare le monete tenute DAL token
    // (proprietà indiretta: proprietario -> token -> deposito)...
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    fun c02_owner_can_pull_funds_held_by_the_token(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_c(&sk, user, b"a1", b"", false, 0, 0);
        pay(tok, 700);
        let store = primary_fungible_store::primary_store(tok, apt());
        fungible_asset::transfer(user, store, primary_fungible_store::ensure_primary_store_exists(@0x123, apt()), 700);
        assert!(bal(@0x123) == 700 && bal(tok) == 0, 0);
    }

    // ...ma dopo burn quei fondi restano all'indirizzo del token e non li prende più nessuno: chi elimina
    // un'opera distrugge anche quello che l'opera possiede. Ora lo può fare solo il proprietario, quindi
    // il danno se lo fa da solo: il sito dovrebbe avvisare prima di far firmare l'eliminazione.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 0x50008, location = aptos_framework::fungible_asset)]
    fun c03_burn_locks_funds_held_by_the_token(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_c(&sk, user, b"a1", b"", false, 0, 0);
        pay(tok, 700);
        let store = primary_fungible_store::primary_store(tok, apt());
        studio::burn(user, tok);
        assert!(bal(tok) == 700, 0);                       // i fondi ci sono ancora
        fungible_asset::transfer(user, store, primary_fungible_store::ensure_primary_store_exists(@0x123, apt()), 700);
    }

    // [I-1] RIESCE (regola del framework, da conoscere): mandare un'opera a 0xfff…f NON la elimina.
    // Il venditore lascia una lapide sul token, lo vende; se il compratore lo "brucia" mandandolo a 0xfff…f,
    // il venditore se lo riprende con object::unburn. Per Maison l'opera è sempre rimasta viva.
    // L'unica eliminazione vera è studio::burn. È lo stesso caso speciale che rende delicato usare
    // 0xfff…f come proprietario dei cassetti (vedi a01-a03).
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, buyer = @0x456)]
    fun c04_token_sent_to_burn_address_returns_to_seller(fx: &signer, publisher: &signer, user: &signer, buyer: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_c(&sk, user, b"a1", b"", false, 0, 0);
        object::burn(user, obj(tok));                      // lapide del venditore
        object::transfer(user, obj(tok), @0x456);          // vendita
        object::transfer(buyer, obj(tok), NOBODY);         // il compratore crede di eliminarla
        assert!(object::owner(obj(tok)) == NOBODY, 0);
        object::unburn(user, obj(tok));                    // il venditore se la riprende
        assert!(object::owner(obj(tok)) == @0x123, 1);
        assert!(studio::is_artwork(tok) && studio::token_of(s(b"a1")) == option::some(tok), 2);
        assert!(option::is_none(&studio::burned_token(s(b"a1"))), 3);
    }

    // [OK-5] Opera in deposito presso un altro contratto (un oggetto di cui il venditore NON ha il signer):
    // il venditore non la elimina (già in v2_tests); chi ha il signer del deposito, cioè il contratto del
    // marketplace, sì. È il proprietario diretto: potrebbe anche trasferirla.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    fun c05_escrow_contract_can_burn_what_it_holds(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_c(&sk, user, b"a1", b"", false, 0, 0);
        let escrow = object::create_object(@0x999);
        object::transfer(user, obj(tok), object::address_from_constructor_ref(&escrow));
        studio::burn(&object::generate_signer(&escrow), tok);
        assert!(!object::is_object(tok) && studio::burned_token(s(b"a1")) == option::some(tok), 0);
    }

    // =====================================================================
    // D. Firme del sito
    // =====================================================================

    fun swap_prefix(msg: vector<u8>, old_len: u64, new_prefix: vector<u8>): vector<u8> {
        let out = new_prefix;
        let i = old_len;
        while (i < vector::length(&msg)) { vector::push_back(&mut out, *vector::borrow(&msg, i)); i = i + 1; };
        out
    }

    // [OK-6] Una firma fatta coi domini della versione 1 (stessi campi, stesso contratto, stessa chiave)
    // non vale nella versione 2.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 3, location = maison::studio)]
    fun d04_v1_start_domain_rejected(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        let v2 = studio::start_message(CHAIN, @0x123, s(b"w-1"), 0, 2000);
        studio::start_work(user, s(b"w-1"), 0, 2000, sign(&sk, swap_prefix(v2, 15, b"MAISON_START_V1")));
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 3, location = maison::studio)]
    fun d05_v1_mint_domain_rejected(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        let v2 = studio::mint_message(CANVAS_HASH, CHAIN, @0x123, s(b"a1"), s(b""), s(b"Title"), s(b"Desc"), s(URI), false, 0, 0, 2000);
        studio::mint(user, CANVAS, s(b"a1"), s(b""), s(b"Title"), s(b"Desc"), s(URI), false, 0, 0, 2000,
            sign(&sk, swap_prefix(v2, 14, b"MAISON_MINT_V2")));
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 3, location = maison::studio)]
    fun d06_v1_edit_domain_rejected(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_c(&sk, user, b"a1", b"", true, 0, 0);
        let v2 = studio::edit_message(CANVAS_HASH, CHAIN, @0x123, tok, 0, s(b"New"), s(b"d"), s(URI), 0, 2000);
        studio::edit(user, CANVAS, tok, s(b"New"), s(b"d"), s(URI), 0, 2000, sign(&sk, swap_prefix(v2, 14, b"MAISON_EDIT_V1")));
    }

    // Stessa chiave del sito usata per un ALTRO contratto (per esempio lo stesso codice pubblicato a un
    // altro indirizzo): la firma non vale qui, perché l'indirizzo del contratto è nei byte firmati.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 3, location = maison::studio)]
    fun d07_signature_for_another_contract_rejected(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        let here = studio::start_message(CHAIN, @0x123, s(b"w-1"), 0, 2000);
        // dominio (15) + rete (1) + contratto (32): riscrivo il contratto con 0x…beef
        let elsewhere = b"MAISON_START_V2";
        vector::push_back(&mut elsewhere, CHAIN);
        vector::append(&mut elsewhere, x"000000000000000000000000000000000000000000000000000000000000beef");
        let msg = swap_prefix(here, 48, elsewhere);
        assert!(vector::length(&msg) == vector::length(&here) && msg != here, 0);
        studio::start_work(user, s(b"w-1"), 0, 2000, sign(&sk, msg));
    }

    // La scadenza è nei byte firmati: non si allunga.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 3, location = maison::studio)]
    fun d08_expiry_cannot_be_extended(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        let sig = sign(&sk, studio::start_message(CHAIN, @0x123, s(b"w-1"), 0, 1500));
        timestamp::update_global_time_for_test_secs(1600);
        studio::start_work(user, s(b"w-1"), 0, 999999, sig);
    }

    // Una firma di conio vale per quell'opera: non conia un'altra opera...
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 3, location = maison::studio)]
    fun d09_mint_signature_bound_to_artwork_id(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        let sig = sign(&sk, studio::mint_message(CANVAS_HASH, CHAIN, @0x123, s(b"a1"), s(b""), s(b"Title"), s(b"Desc"), s(URI),
            false, 0, 0, 2000));
        studio::mint(user, CANVAS, s(b"a2"), s(b""), s(b"Title"), s(b"Desc"), s(URI), false, 0, 0, 2000, sig);
    }

    // ...né la stessa opera con un'altra immagine (URI).
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 3, location = maison::studio)]
    fun d10_mint_signature_bound_to_uri(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        let sig = sign(&sk, studio::mint_message(CANVAS_HASH, CHAIN, @0x123, s(b"a1"), s(b""), s(b"Title"), s(b"Desc"), s(URI),
            false, 0, 0, 2000));
        studio::mint(user, CANVAS, s(b"a1"), s(b""), s(b"Title"), s(b"Desc"), s(b"https://evil.example/x"), false, 0, 0, 2000, sig);
    }

    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 3, location = maison::studio)]
    fun d11_edit_signature_bound_to_uri(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        let tok = mint_c(&sk, user, b"a1", b"", true, 0, 0);
        let sig = sign(&sk, studio::edit_message(CANVAS_HASH, CHAIN, @0x123, tok, 0, s(b"New"), s(b"d"), s(URI), 0, 2000));
        studio::edit(user, CANVAS, tok, s(b"New"), s(b"d"), s(b"https://evil.example/x"), 0, 2000, sig);
    }

    // Una firma d'inizio lavoro vale per quella commissione.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 3, location = maison::studio)]
    fun d12_start_signature_bound_to_commission_id(fx: &signer, publisher: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);
        let sig = sign(&sk, studio::start_message(CHAIN, @0x123, s(b"w-1"), 0, 2000));
        studio::start_work(user, s(b"w-2"), 0, 2000, sig);
    }

    // =====================================================================
    // E. Amministrazione ed eventi
    // =====================================================================

    // [I-5] RIESCE: un'offerta di amministrazione non scade mai e nessun'altra azione la cancella.
    // Un anno dopo, con contratto in pausa e chiave del sito cambiata, l'indirizzo offerto accetta ancora.
    // Per ritirarla l'amministratore deve fare una nuova offerta (per esempio a se stesso).
    #[test(fx = @aptos_framework, publisher = @maison, admin2 = @0x789)]
    fun e01_admin_offer_never_expires(fx: &signer, publisher: &signer, admin2: &signer) {
        let _sk = key_setup(fx, publisher);
        studio::offer_admin(publisher, @0x789);
        timestamp::update_global_time_for_test_secs(1000 + 365 * 24 * 3600);
        studio::set_paused(publisher, true);
        let (_sk2, pk2) = ed25519::generate_keys();
        studio::set_signer_key(publisher, ed25519::validated_public_key_to_bytes(&pk2));
        assert!(studio::pending_admin() == option::some(@0x789), 0);
        studio::accept_admin(admin2);
        assert!(studio::admin() == @0x789 && studio::is_paused(), 1);
    }

    // [M-2] RIESCE (per il ladro): l'amministratore è UNA chiave. Chi la ruba mette la sua chiave del sito,
    // passa l'amministrazione a un suo indirizzo e da lì incassa tutto: le commissioni nuove e la quota
    // Maison di ogni cassetto, anche quella maturata PRIMA del furto. Indietro non si torna
    // (old_admin_cannot_take_back in attack_tests) e il contratto è immutabile: nessuno lo può riparare.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123, thief = @0x456)]
    fun e03_stolen_admin_key_takes_everything_for_good(fx: &signer, publisher: &signer, user: &signer,
                                                       thief: &signer) {
        let sk = key_setup(fx, publisher);
        mint_c(&sk, user, b"a1", b"", false, 250, 0);
        pay(studio::drawer_of(s(b"a1")), 1000);              // royalty maturate prima del furto
        // il ladro firma come amministratore (qui: publisher)
        let (thief_sk, thief_pk) = ed25519::generate_keys();
        studio::set_signer_key(publisher, ed25519::validated_public_key_to_bytes(&thief_pk));
        studio::offer_admin(publisher, @0x456);
        studio::accept_admin(thief);
        assert!(studio::admin() == @0x456, 0);
        // la quota Maison del cassetto va a lui (v5: la ritira da solo; quella del titolare resta sua)
        studio::withdraw_maison_royalties(thief, s(b"a1"));
        assert!(bal(@0x456) == 500 && bal(@maison) == 0 && bal(@0x123) == 0, 1);
        studio::withdraw_royalties(user, s(b"a1"), apt());
        assert!(bal(@0x456) == 500 && bal(@0x123) == 500, 3);
        // e le commissioni dei clienti, con firme fatte dalla SUA chiave
        mint_c(&thief_sk, user, b"a2", b"", false, 0, 100);
        assert!(bal(@0x456) == 600 && bal(@0x123) == 400, 2);
    }

    // [OK-7] Ogni azione che cambia lo stato emette il suo evento, una volta sola.
    #[test(fx = @aptos_framework, publisher = @maison, admin2 = @0x789, user = @0x123)]
    fun e02_every_state_change_emits_exactly_one_event(fx: &signer, publisher: &signer, admin2: &signer, user: &signer) {
        let sk = key_setup(fx, publisher);                                   // SignerKeyChanged n.1
        fund(@0x123, 1000);
        start_c(&sk, user, b"w-1", 100);                                     // WorkStarted n.1
        start_c(&sk, user, b"w-2", 100);                                     // WorkStarted n.2
        studio::refund(publisher, s(b"w-2"));                                // Refunded
        let tok = mint_c(&sk, user, b"a1", b"w-1", true, 250, 50);           // Minted
        let msg = studio::edit_message(CANVAS_HASH, CHAIN, @0x123, tok, 0, s(b"New"), s(b"d"), s(URI), 10, 2000);
        studio::edit(user, CANVAS, tok, s(b"New"), s(b"d"), s(URI), 10, 2000, sign(&sk, msg));   // Edited
        pay(studio::drawer_of(s(b"a1")), 100);
        studio::withdraw_royalties(user, s(b"a1"), apt());                   // RoyaltyWithdrawn
        studio::burn(user, tok);                                             // Burned
        studio::set_paused(publisher, true);                                 // PausedChanged
        studio::offer_admin(publisher, @0x789);                              // AdminOffered
        studio::accept_admin(admin2);                                         // AdminChanged
        assert!(vector::length(&event::emitted_events<studio::WorkStarted>()) == 2, 0);
        assert!(vector::length(&event::emitted_events<studio::Refunded>()) == 1, 1);
        assert!(vector::length(&event::emitted_events<studio::Minted>()) == 1, 2);
        assert!(vector::length(&event::emitted_events<studio::Edited>()) == 1, 3);
        assert!(vector::length(&event::emitted_events<studio::RoyaltyWithdrawn>()) == 1, 4);
        assert!(vector::length(&event::emitted_events<studio::Burned>()) == 1, 5);
        assert!(vector::length(&event::emitted_events<studio::PausedChanged>()) == 1, 6);
        assert!(vector::length(&event::emitted_events<studio::SignerKeyChanged>()) == 1, 7);
        assert!(vector::length(&event::emitted_events<studio::AdminOffered>()) == 1, 8);
        assert!(vector::length(&event::emitted_events<studio::AdminChanged>()) == 1, 9);
        // il denaro: 100 + 100 - 100 (rimborso) + 50 (conio) + 10 (modifica) + 50 (metà royalty) al vecchio
        // amministratore; all'utente 1000 - 100 - 100 + 100 - 50 - 10 + 50
        assert!(bal(@maison) == 210 && bal(@0x123) == 890, 10);
    }

    // =====================================================================
    // D (seguito). [OK-8] mint.py e chain.py: stessi byte di Move
    // I tre test d01-d03 e le costanti CHAIN_PY_* sono GENERATI eseguendo mint.py e chain.py di questo ramo
    // (generatore dell'audit gen_diff.py, seme fisso, config finto: nessun .env letto, nessuna rete).
    // =====================================================================

    #[test]
    fun d01_python_start_bytes_match_move() {
        assert!(studio::start_message(128, @0x00ff74d993b45e127e3acf0ccad8dac1bc763f8b384e0cfdde65044f83f3a1f1, utf8(x"78"), 18446744073709551615, 256)
            == x"4d4149534f4e5f53544152545f563280000000000000000000000000000000000000000000000000000000000000cafe00ff74d993b45e127e3acf0ccad8dac1bc763f8b384e0cfdde65044f83f3a1f10178ffffffffffffffff0001000000000000", 0);
        assert!(studio::start_message(128, @0xe07474f34e6079f6b0c9ca90b9535f131cc2bf9c9a82633ac28e0ccd2f493345, utf8(x"c39f"), 9223372036854775808, 1)
            == x"4d4149534f4e5f53544152545f563280000000000000000000000000000000000000000000000000000000000000cafee07474f34e6079f6b0c9ca90b9535f131cc2bf9c9a82633ac28e0ccd2f49334502c39f00000000000000800100000000000000", 1);
        assert!(studio::start_message(1, @0x000000000000000000000000000000000000000000000000000000000000d9e4, utf8(x"cea9c3a95cf09d849e2d61395f39395a5fc39f39e4b8adc3a9e697a5e69cac"), 100000000, 255)
            == x"4d4149534f4e5f53544152545f563201000000000000000000000000000000000000000000000000000000000000cafe000000000000000000000000000000000000000000000000000000000000d9e41fcea9c3a95cf09d849e2d61395f39395a5fc39f39e4b8adc3a9e697a5e69cac00e1f50500000000ff00000000000000", 2);
        assert!(studio::start_message(4, @0xffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff, utf8(x"5c7e20c39f5c5ae4b8ad395fc39f2de4b8adc3a822cea9202261e697a5e69cac615fe697a5e69cac615a2d5acea9c39f2d5c7ecea97ef09f8ea8f09f8ea839"), 18446744073709551615, 1)
            == x"4d4149534f4e5f53544152545f563204000000000000000000000000000000000000000000000000000000000000cafeffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff3f5c7e20c39f5c5ae4b8ad395fc39f2de4b8adc3a822cea9202261e697a5e69cac615fe697a5e69cac615a2d5acea9c39f2d5c7ecea97ef09f8ea8f09f8ea839ffffffffffffffff0100000000000000", 3);
        assert!(studio::start_message(127, @0x000000000000000000000000000000000000000000000000000000000000e99b, utf8(x"7e39205acea9275f22226139c3a8615c207ecea9e4b8adc39fc3a9272d7e2722cea95af09d849e27cea9cea9612d27225f5ae4b8ad2de4b8ad5cf09d849ec39f"), 127, 128)
            == x"4d4149534f4e5f53544152545f56327f000000000000000000000000000000000000000000000000000000000000cafe000000000000000000000000000000000000000000000000000000000000e99b407e39205acea9275f22226139c3a8615c207ecea9e4b8adc39fc3a9272d7e2722cea95af09d849e27cea9cea9612d27225f5ae4b8ad2de4b8ad5cf09d849ec39f7f000000000000008000000000000000", 4);
        assert!(studio::start_message(127, @0x420656211f536aca78e5f71b035401dd9e04138b7b1b47ad7785198dd483a2d4, utf8(x"22e697a5e69cace4b8adc39f202d20f09d849ee4b8ad7ee4b8ade4b8ad5ce4b8ade697a5e69cac22"), 10549671467928874202, 1)
            == x"4d4149534f4e5f53544152545f56327f000000000000000000000000000000000000000000000000000000000000cafe420656211f536aca78e5f71b035401dd9e04138b7b1b47ad7785198dd483a2d42822e697a5e69cace4b8adc39f202d20f09d849ee4b8ad7ee4b8ade4b8ad5ce4b8ade697a5e69cac22da6cf9364ef667920100000000000000", 5);
    }

    #[test]
    fun d02_python_mint_bytes_match_move() {
        assert!(studio::mint_message(CANVAS_HASH, 1, @0x0090ed645ba57e02e54d12beb10898d83d1849d9a6e5624046b92aa5b8ad8490, utf8(x"5c"), utf8(x""),
            utf8(x"20"),
            utf8(x""),
            utf8(x"697066733a2f2f7575"),
            true, 999, 0, 65535)
            == x"4d4149534f4e5f4d494e545f563401000000000000000000000000000000000000000000000000000000000000cafe0090ed645ba57e02e54d12beb10898d83d1849d9a6e5624046b92aa5b8ad8490015c0001200009697066733a2f2f757501e7030000000000000000000000000000ffff000000000000208eb0314ecf609db2ffbc79b2a046c287d00c12b68abda825555f71802e1ad1f1", 6);
        assert!(studio::mint_message(CANVAS_HASH, 255, @0x007e356f40d93bac3eb2ba9e663bfb8bf944216e4d753084e4d81c628b706122, utf8(x"7ec3a9e4b8ad202d39e697a5e69cac5f7e39cea92d2dc3a8f09f8ea8c3a8225ce4b8ad5f6120e697a5e69cac2dc3a8e4b8ad20c3a85c39f09d849ef09f8ea822"), utf8(x"615a22c3a8397e5c2dc39f2df09f8ea87e5c5cf09f8ea8c3a8c39f205cf09f8ea85f2220f09d849ecea927f09f8ea87ee4b8ad22e4b8ad20e697a5e69cac7e2d"),
            utf8(x"205f7e22f09d849e7e6120c3a861206139e697a5e69cac39c3a8f09d849e27c3a85ccea92d5ff09d849e2d5a5ac3a9f09f8ea8e697a5e69cac39e4b8ad7ec39f5c5a22f09d849e27f09f8ea827e697a5e69cac39c39f20207e5a5f5fe697a5e69cace697a5e69cace4b8ad5a22f09d849ec39f2d5cf09d849e5cf09d849e5c78"),
            utf8(x"c39ff09d849e39e697a5e69cac61e4b8ad7ec3a9c3a8225c27c3a8c3a9202722612d5af09f8ea8392d22c39f225fc3a8c3a95ce697a5e69cac22c3a9f09f8ea82de4b8adf09f8ea8e4b8ad5f5c5ac39f5f61615ff09d849ecea9e697a5e69cac5c39cea95f5cf09f8ea820cea9f09d849e275cc3a939225cf09d849ef09d849ee4b8ad2d275a5a7e392239397e2720e697a5e69cac392761e697a5e69cacc39f27c3a9c3a820c3a922f09f8ea8e697a5e69cac7ec39fc3a8275cf09d849e20c3a87e22e4b8adc39ff09d849e225f5a5f5c5f5ccea9c39f61cea97e5c5a7ecea961225acea961c39fc3a820202222c3a82d5c5c2727cea9f09d849e395f227ec39fc39f20202022f09f8ea82d2dcea95c5a392df09f8ea820c3a961cea9e4b8ad5c5a22276139f09f8ea85a5af09d849ee697a5e69cace4b8ad277ef09d849ec39f20f09d849e207e7ee697a5e69caccea95af09f8ea8c3a97e39f09d849ec3a82de697a5e69caccea9e4b8ad2061225ac39f5c27615c7ec39f7e20c3a8c3a8615ae4b8ad39393927392d272227272022e4b8adc3a9f09f8ea8e697a5e69cace4b8ad7ec39f27e4b8adf09f8ea85a5f5a395ce697a5e69cace697a5e69cac615ccea9c3a820c39fe4b8ad2d27f09f8ea82020c39f207ec3a87e6161397e615f39c3a8cea9e4b8ad2dc39fcea9e697a5e69cacc3a8f09f8ea839275fc3a9e697a5e69cacc3a9c39ff09d849ef09d849e20e4b8ad2722f09f8ea85fe697a5e69cace4b8ade697a5e69cac2727c3a8f09d849e222dc39f2dc3a9f09d849ef09f8ea85ce697a5e69cacc39fe4b8ad7ecea9e697a5e69cacf09f8ea8f09d849ee4b8ad27f09f8ea861f09f8ea8cea922cea9f09f8ea8e697a5e69cacf09d849e615f7ecea9c3a839f09d849e61c3a9f09f8ea82d5c7e612dc3a8f09f8ea85a7e5ae697a5e69caccea95acea9275cf09f8ea87e5cf09d849e5f5a7e5a5c2761f09d849e615f272720e697a5e69cacf09f8ea85f207e61277ee697a5e69cac5a205c5f5f61f09f8ea8f09d849e5a2727615c2739c3a939c39f7ef09d849e5acea9c3a8f09d849e61cea9615fe697a5e69cacc3a87e5cc39f22e4b8adcea92039f09f8ea8c3a8c39f39cea939c3a920c3a8f09d849e5a22f09d849e2d5c7ef09d849e7ee697a5e69cacc3a822c39f7ec3a85ae4b8adcea9cea9c3a95cc39f5f5ac3a8c39f615f5c7e616127f09d849ef09d849e225a2d5cf09f8ea8e4b8ad5a61e697a5e69cacc3a95a5ac39f7ecea9225a392d612d2de697a5e69cac5ff09f8ea827c3a9e4b8ad39c3a9c3a82dc3a8205c27f09d849e7ee697a5e69cacc39f27cea9c3a95c5c39e4b8ad612d2dc39ff09d849e7ec39f5c2d5c5fcea9c3a92d5c2d5fe697a5e69cace697a5e69cace4b8adf09f8ea822f09d849e22397e275fc3a9e697a5e69cac5cc39fcea920c39f6139e697a5e69cacc39f61f09d849ec39fe697a5e69cac20cea927cea9c3a87ee4b8ade4b8ad205a20f09f8ea83927c39fc3a9e697a5e69cacf09f8ea8c3a8c3a927f09f8ea85cf09f8ea85f5f5ae697a5e69cace697a5e69cace4b8adc3a85fc3a9e4b8adc3a8f09f8ea839c3a85c5c207ef09f8ea85a22cea9e697a5e69cac27cea9c3a9e697a5e69cace4b8ad5a27f09f8ea86161e4b8ad7e5ac3a839c3a83961395a5acea97e61e4b8ad5a395c39c3a8e4b8ad7e2d202727e697a5e69cac27e697a5e69cacf09f8ea839cea9275c2de697a5e69cace4b8adc39ff09f8ea822f09f8ea8cea97ec3a820c3a8c3a9f09d849ef09d849e22f09f8ea8225a5c39c3a85a5fe697a5e69cace4b8adc3a8f09d849ee697a5e69cac27c3a8f09d849ef09f8ea820c39f612d6120cea9c39f2d205ff09f8ea85c7e275fc39f7e20227ec3a82dc3a93939e4b8adf09f8ea82de4b8ad61cea9e4b8ad39cea92d5a5f5fc39fc3a9c39fc3a9e4b8ad225a2de697a5e69cace697a5e69cac22e697a5e69caccea92dc3a97ecea9cea9c3a9c3a8f09d849ee697a5e69cac5cf09f8ea8cea9e4b8ad5fc39f2d20205c275c5a7ee4b8ad27c39f5fe697a5e69cacc3a8615a27c3a961cea9c39ff09d849e2061c3a927c3a9c39f7e5ff09d849e5ae697a5e69cacf09d849e2d5ce697a5e69cac225ac3a95ff09f8ea8cea9f09f8ea8c39f2d22cea9f09f8ea8c3a9f09f8ea8c3a9e4b8adcea95c5a7ecea9e4b8ade4b8ad39c39ff09d849e202df09d849e20c3a8c39f27f09f8ea861e4b8ad6161c3a8c3a85fc39fcea922cea9f09d849ef09f8ea85f225ac39f2df09d849e61e4b8ade4b8ad20c3a961cea939e4b8ad39c3a82d2d5fcea9e4b8adc39f5af09f8ea85c5fc3a87e2dc3a9c3a8c3a86122e4b8ade4b8ad5c5cf09f8ea8e697a5e69cac20e4b8adf09f8ea822c3a8c3a9cea95cc3a85a7ecea9e697a5e69cac27c3a95ae697a5e69cac277ec3a9c3a9c3a83939f09f8ea8cea9e697a5e69cace697a5e69cac22c39f202dcea95ac39f225ff09f8ea839c39f22c3a95ac39fe4b8ad7e5ac3a9e697a5e69cac61cea920c3a9f09f8ea8e697a5e69cacc3a861205cc3a82d396127f09d849e7e2de4b8ad5cc3a820c3a9f09f8ea82d7ec39fcea95c5f2d7e7ef09d849ee4b8ad5acea9c39f39c39ff09f8ea85f39c3a8e697a5e69cac5cc3a95ff09d849e272227c39fc3a8c3a85fc39f225f7ef09d849e20c3a82de4b8ad27c3a8397e395a2de4b8ad5fc3a8e4b8adc39f202d5cf09d849ec3a9205cc3a8e4b8ad5c2d5f61c39fe697a5e69cac5ce697a5e69cac5c61cea9cea9f09d849e5c615c5a7e39c39f5f5f22c3a92d2de697a5e69cac222222c3a8c39f20c3a85f2d5fc3a95f7ec3a85ae4b8adc3a9f09d849e5cf09f8ea8c39f5a"),
            utf8(x"68747470733a2f2f757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575"),
            true, 0, 127, 1)
            == x"4d4149534f4e5f4d494e545f5634ff000000000000000000000000000000000000000000000000000000000000cafe007e356f40d93bac3eb2ba9e663bfb8bf944216e4d753084e4d81c628b706122407ec3a9e4b8ad202d39e697a5e69cac5f7e39cea92d2dc3a8f09f8ea8c3a8225ce4b8ad5f6120e697a5e69cac2dc3a8e4b8ad20c3a85c39f09d849ef09f8ea82240615a22c3a8397e5c2dc39f2df09f8ea87e5c5cf09f8ea8c3a8c39f205cf09f8ea85f2220f09d849ecea927f09f8ea87ee4b8ad22e4b8ad20e697a5e69cac7e2d8001205f7e22f09d849e7e6120c3a861206139e697a5e69cac39c3a8f09d849e27c3a85ccea92d5ff09d849e2d5a5ac3a9f09f8ea8e697a5e69cac39e4b8ad7ec39f5c5a22f09d849e27f09f8ea827e697a5e69cac39c39f20207e5a5f5fe697a5e69cace697a5e69cace4b8ad5a22f09d849ec39f2d5cf09d849e5cf09d849e5c788010c39ff09d849e39e697a5e69cac61e4b8ad7ec3a9c3a8225c27c3a8c3a9202722612d5af09f8ea8392d22c39f225fc3a8c3a95ce697a5e69cac22c3a9f09f8ea82de4b8adf09f8ea8e4b8ad5f5c5ac39f5f61615ff09d849ecea9e697a5e69cac5c39cea95f5cf09f8ea820cea9f09d849e275cc3a939225cf09d849ef09d849ee4b8ad2d275a5a7e392239397e2720e697a5e69cac392761e697a5e69cacc39f27c3a9c3a820c3a922f09f8ea8e697a5e69cac7ec39fc3a8275cf09d849e20c3a87e22e4b8adc39ff09d849e225f5a5f5c5f5ccea9c39f61cea97e5c5a7ecea961225acea961c39fc3a820202222c3a82d5c5c2727cea9f09d849e395f227ec39fc39f20202022f09f8ea82d2dcea95c5a392df09f8ea820c3a961cea9e4b8ad5c5a22276139f09f8ea85a5af09d849ee697a5e69cace4b8ad277ef09d849ec39f20f09d849e207e7ee697a5e69caccea95af09f8ea8c3a97e39f09d849ec3a82de697a5e69caccea9e4b8ad2061225ac39f5c27615c7ec39f7e20c3a8c3a8615ae4b8ad39393927392d272227272022e4b8adc3a9f09f8ea8e697a5e69cace4b8ad7ec39f27e4b8adf09f8ea85a5f5a395ce697a5e69cace697a5e69cac615ccea9c3a820c39fe4b8ad2d27f09f8ea82020c39f207ec3a87e6161397e615f39c3a8cea9e4b8ad2dc39fcea9e697a5e69cacc3a8f09f8ea839275fc3a9e697a5e69cacc3a9c39ff09d849ef09d849e20e4b8ad2722f09f8ea85fe697a5e69cace4b8ade697a5e69cac2727c3a8f09d849e222dc39f2dc3a9f09d849ef09f8ea85ce697a5e69cacc39fe4b8ad7ecea9e697a5e69cacf09f8ea8f09d849ee4b8ad27f09f8ea861f09f8ea8cea922cea9f09f8ea8e697a5e69cacf09d849e615f7ecea9c3a839f09d849e61c3a9f09f8ea82d5c7e612dc3a8f09f8ea85a7e5ae697a5e69caccea95acea9275cf09f8ea87e5cf09d849e5f5a7e5a5c2761f09d849e615f272720e697a5e69cacf09f8ea85f207e61277ee697a5e69cac5a205c5f5f61f09f8ea8f09d849e5a2727615c2739c3a939c39f7ef09d849e5acea9c3a8f09d849e61cea9615fe697a5e69cacc3a87e5cc39f22e4b8adcea92039f09f8ea8c3a8c39f39cea939c3a920c3a8f09d849e5a22f09d849e2d5c7ef09d849e7ee697a5e69cacc3a822c39f7ec3a85ae4b8adcea9cea9c3a95cc39f5f5ac3a8c39f615f5c7e616127f09d849ef09d849e225a2d5cf09f8ea8e4b8ad5a61e697a5e69cacc3a95a5ac39f7ecea9225a392d612d2de697a5e69cac5ff09f8ea827c3a9e4b8ad39c3a9c3a82dc3a8205c27f09d849e7ee697a5e69cacc39f27cea9c3a95c5c39e4b8ad612d2dc39ff09d849e7ec39f5c2d5c5fcea9c3a92d5c2d5fe697a5e69cace697a5e69cace4b8adf09f8ea822f09d849e22397e275fc3a9e697a5e69cac5cc39fcea920c39f6139e697a5e69cacc39f61f09d849ec39fe697a5e69cac20cea927cea9c3a87ee4b8ade4b8ad205a20f09f8ea83927c39fc3a9e697a5e69cacf09f8ea8c3a8c3a927f09f8ea85cf09f8ea85f5f5ae697a5e69cace697a5e69cace4b8adc3a85fc3a9e4b8adc3a8f09f8ea839c3a85c5c207ef09f8ea85a22cea9e697a5e69cac27cea9c3a9e697a5e69cace4b8ad5a27f09f8ea86161e4b8ad7e5ac3a839c3a83961395a5acea97e61e4b8ad5a395c39c3a8e4b8ad7e2d202727e697a5e69cac27e697a5e69cacf09f8ea839cea9275c2de697a5e69cace4b8adc39ff09f8ea822f09f8ea8cea97ec3a820c3a8c3a9f09d849ef09d849e22f09f8ea8225a5c39c3a85a5fe697a5e69cace4b8adc3a8f09d849ee697a5e69cac27c3a8f09d849ef09f8ea820c39f612d6120cea9c39f2d205ff09f8ea85c7e275fc39f7e20227ec3a82dc3a93939e4b8adf09f8ea82de4b8ad61cea9e4b8ad39cea92d5a5f5fc39fc3a9c39fc3a9e4b8ad225a2de697a5e69cace697a5e69cac22e697a5e69caccea92dc3a97ecea9cea9c3a9c3a8f09d849ee697a5e69cac5cf09f8ea8cea9e4b8ad5fc39f2d20205c275c5a7ee4b8ad27c39f5fe697a5e69cacc3a8615a27c3a961cea9c39ff09d849e2061c3a927c3a9c39f7e5ff09d849e5ae697a5e69cacf09d849e2d5ce697a5e69cac225ac3a95ff09f8ea8cea9f09f8ea8c39f2d22cea9f09f8ea8c3a9f09f8ea8c3a9e4b8adcea95c5a7ecea9e4b8ade4b8ad39c39ff09d849e202df09d849e20c3a8c39f27f09f8ea861e4b8ad6161c3a8c3a85fc39fcea922cea9f09d849ef09f8ea85f225ac39f2df09d849e61e4b8ade4b8ad20c3a961cea939e4b8ad39c3a82d2d5fcea9e4b8adc39f5af09f8ea85c5fc3a87e2dc3a9c3a8c3a86122e4b8ade4b8ad5c5cf09f8ea8e697a5e69cac20e4b8adf09f8ea822c3a8c3a9cea95cc3a85a7ecea9e697a5e69cac27c3a95ae697a5e69cac277ec3a9c3a9c3a83939f09f8ea8cea9e697a5e69cace697a5e69cac22c39f202dcea95ac39f225ff09f8ea839c39f22c3a95ac39fe4b8ad7e5ac3a9e697a5e69cac61cea920c3a9f09f8ea8e697a5e69cacc3a861205cc3a82d396127f09d849e7e2de4b8ad5cc3a820c3a9f09f8ea82d7ec39fcea95c5f2d7e7ef09d849ee4b8ad5acea9c39f39c39ff09f8ea85f39c3a8e697a5e69cac5cc3a95ff09d849e272227c39fc3a8c3a85fc39f225f7ef09d849e20c3a82de4b8ad27c3a8397e395a2de4b8ad5fc3a8e4b8adc39f202d5cf09d849ec3a9205cc3a8e4b8ad5c2d5f61c39fe697a5e69cac5ce697a5e69cac5c61cea9cea9f09d849e5c615c5a7e39c39f5f5f22c3a92d2de697a5e69cac222222c3a8c39f20c3a85f2d5fc3a95f7ec3a85ae4b8adc3a9f09d849e5cf09f8ea8c39f5a800468747470733a2f2f7575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575750100000000000000007f000000000000000100000000000000208eb0314ecf609db2ffbc79b2a046c287d00c12b68abda825555f71802e1ad1f1", 7);
        assert!(studio::mint_message(CANVAS_HASH, 4, @0x0086d5055116c67621e9c751353cc58aa8c09d9e1bb3d55e0ddeb777186a7d44, utf8(x"397e5cc3a820615fcea97822"), utf8(x"61f09d849ec3a8392d612d61c39ff09d849e5c7e5ce697a5e69cac5f22c3a9c3a939c3a827c3a95f275c"),
            utf8(x"c39f275fc3a87e5cc39fc39f277ec39f272d275ccea920c39f5f22207e7e22c3a97e2d207e61e4b8ade697a5e69cac22c3a9f09f8ea8227e5f7e27225fcea95fe4b8ade697a5e69cac2d7e205f7ef09d849e222dc39f205fe697a5e69cacc3a9c3a93939e4b8ad2261c3a9e697a5e69cac2022f09d849e2761205c395a2d27"),
            utf8(x"7ef09d849e61f09f8ea8c3a8e4b8ad2d2d27e4b8ad5f2d7e7ef09f8ea8e4b8ad39c39f5cf09f8ea85f20225f5cf09f8ea82d5c5ff09f8ea8205ff09f8ea8207ef09f8ea8cea939f09d849ef09f8ea8c3a8e697a5e69cacc39f2020e4b8adc39fe4b8adf09f8ea82dc3a861c3a8e4b8ad5fcea92dc39f27f09f8ea85c5a787e"),
            utf8(x"697066733a2f2f7575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575"),
            true, 1, 127, 65535)
            == x"4d4149534f4e5f4d494e545f563404000000000000000000000000000000000000000000000000000000000000cafe0086d5055116c67621e9c751353cc58aa8c09d9e1bb3d55e0ddeb777186a7d440c397e5cc3a820615fcea978222a61f09d849ec3a8392d612d61c39ff09d849e5c7e5ce697a5e69cac5f22c3a9c3a939c3a827c3a95f275c7fc39f275fc3a87e5cc39fc39f277ec39f272d275ccea920c39f5f22207e7e22c3a97e2d207e61e4b8ade697a5e69cac22c3a9f09f8ea8227e5f7e27225fcea95fe4b8ade697a5e69cac2d7e205f7ef09d849e222dc39f205fe697a5e69cacc3a9c3a93939e4b8ad2261c3a9e697a5e69cac2022f09d849e2761205c395a2d277f7ef09d849e61f09f8ea8c3a8e4b8ad2d2d27e4b8ad5f2d7e7ef09f8ea8e4b8ad39c39f5cf09f8ea85f20225f5cf09f8ea82d5c5ff09f8ea8205ff09f8ea8207ef09f8ea8cea939f09d849ef09f8ea8c3a8e697a5e69cacc39f2020e4b8adc39fe4b8adf09f8ea82dc3a861c3a8e4b8ad5fcea92dc39f27f09f8ea85c5a787e3c697066733a2f2f75757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575750101000000000000007f00000000000000ffff000000000000208eb0314ecf609db2ffbc79b2a046c287d00c12b68abda825555f71802e1ad1f1", 8);
        assert!(studio::mint_message(CANVAS_HASH, 1, @0x00bef7bea7a941ce2d21d673982d160090b53ba7a665bfa456a4cb4f9ccf23cd, utf8(x"2dc39fc3a82739e4b8ad787e"), utf8(x""),
            utf8(x"e697a5e69cac61f09d849e2de4b8ad22f09f8ea8c3a82220392de697a5e69cac2022c39f2d39e697a5e69cac617ec39ff09d849ee4b8ad5f5af09f8ea8c39ff09f8ea8e697a5e69cac7e3922c3a8e4b8ad5fe697a5e69cac395f5f39e697a5e69cacc3a87e7ec3a839395ce697a5e69cac5a5c615acea9e697a5e69cac273920"),
            utf8(x"39f09d849ec3a8e4b8ad615a5c22225fc3a9e4b8ad7ee697a5e69cacc3a95cc39fcea9c3a9f09f8ea82df09d849ef09d849ec3a85a27c39f5fe4b8ad5cc3a927e697a5e69cacc3a85c61c3a82df09f8ea8e4b8ade4b8adf09d849e5af09d849ec3a9c3a827c3a87ee697a5e69cac2022f09f8ea861f09f8ea85ccea927787878"),
            utf8(x"697066733a2f2f7575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575"),
            false, 0, 100000000, 256)
            == x"4d4149534f4e5f4d494e545f563401000000000000000000000000000000000000000000000000000000000000cafe00bef7bea7a941ce2d21d673982d160090b53ba7a665bfa456a4cb4f9ccf23cd0c2dc39fc3a82739e4b8ad787e008001e697a5e69cac61f09d849e2de4b8ad22f09f8ea8c3a82220392de697a5e69cac2022c39f2d39e697a5e69cac617ec39ff09d849ee4b8ad5f5af09f8ea8c39ff09f8ea8e697a5e69cac7e3922c3a8e4b8ad5fe697a5e69cac395f5f39e697a5e69cacc3a87e7ec3a839395ce697a5e69cac5a5c615acea9e697a5e69cac273920800139f09d849ec3a8e4b8ad615a5c22225fc3a9e4b8ad7ee697a5e69cacc3a95cc39fcea9c3a9f09f8ea82df09d849ef09d849ec3a85a27c39f5fe4b8ad5cc3a927e697a5e69cacc3a85c61c3a82df09f8ea8e4b8ade4b8adf09d849e5af09d849ec3a9c3a827c3a87ee697a5e69cac2022f09f8ea861f09f8ea85ccea9277878788101697066733a2f2f757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757500000000000000000000e1f505000000000001000000000000208eb0314ecf609db2ffbc79b2a046c287d00c12b68abda825555f71802e1ad1f1", 9);
        assert!(studio::mint_message(CANVAS_HASH, 4, @0xffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff, utf8(x"39c3a95fc3a8e4b8ad61c3a87e2d397ee4b8adf09d849e5fc3a8395c5a6127c39f"), utf8(x"7e"),
            utf8(x"5f2739e697a5e69cac5af09d849e6127f09f8ea8202df09d849ec3a95ff09d849e3927cea961202227e697a5e69cac22225f5a272d225ae4b8adc39f"),
            utf8(x"27cea939392df09d849ee697a5e69cac2d2d7e615ff09d849ee4b8ad22c39fcea9c39ff09d849ee4b8adc3a8275a61c39f5a275f20c3a9e697a5e69caccea9e697a5e69caccea9c39f615fcea95c5ff09d849e39c3a8c3a9e697a5e69cacf09f8ea8c39f61cea9f09d849e2d2d5f5f2dcea927e4b8adc39f225fe4b8ad3961c3a95ff09d849e7ee4b8ad20395f5cc3a9395cf09f8ea8f09d849ec3a8f09f8ea8395cc39f61615fe697a5e69cac5fc39f61f09f8ea87ec39fc3a85ac3a97e2d7e5a5c61227ef09f8ea861e697a5e69cacc3a85ff09f8ea8c3a8cea920f09f8ea87ef09d849e39f09d849ec3a9e697a5e69cac7e39f09f8ea8225ae4b8adc3a95c5f22c39fcea9e4b8adc3a9f09f8ea8c3a920392dcea927cea9277ec3a86139c3a839c39f202dc3a8f09d849e6120e4b8ad20e4b8adc3a8f09f8ea8f09d849e22272027612d207e2261cea97e61e4b8adc39f7e2222c3a87e5c2722f09d849e61c39f7e5cf09f8ea839c3a8e4b8ad5fe4b8ad5ff09f8ea85fcea961f09d849e6127c3a8e4b8ad5ff09d849ec39f7ec39f5c2727e4b8ad6122c3a8615ff09d849ee697a5e69cac2039275ccea95a39c3a9225ac3a839f09d849e61c3a9f09d849ec39f5a5f27f09d849e5cf09f8ea8c39f5ce697a5e69cac61f09d849e39c3a8e4b8ad275ac3a95fcea9e697a5e69caccea9205f5af09d849ee697a5e69cace697a5e69cac39cea9e4b8ad39205ff09f8ea85fc3a9c3a8e4b8ad61615a39c3a87e205cc39fc3a820cea927c39ff09f8ea85fc3a87ef09d849ec3a8c3a9e4b8ad5c2de697a5e69cac20f09f8ea8c3a8c3a9395f2d392d5ac3a9"),
            utf8(x"697066733a2f2f7575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575"),
            false, 999, 255, 1)
            == x"4d4149534f4e5f4d494e545f563404000000000000000000000000000000000000000000000000000000000000cafeffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff2139c3a95fc3a8e4b8ad61c3a87e2d397ee4b8adf09d849e5fc3a8395c5a6127c39f017e3c5f2739e697a5e69cac5af09d849e6127f09f8ea8202df09d849ec3a95ff09d849e3927cea961202227e697a5e69cac22225f5a272d225ae4b8adc39fd80427cea939392df09d849ee697a5e69cac2d2d7e615ff09d849ee4b8ad22c39fcea9c39ff09d849ee4b8adc3a8275a61c39f5a275f20c3a9e697a5e69caccea9e697a5e69caccea9c39f615fcea95c5ff09d849e39c3a8c3a9e697a5e69cacf09f8ea8c39f61cea9f09d849e2d2d5f5f2dcea927e4b8adc39f225fe4b8ad3961c3a95ff09d849e7ee4b8ad20395f5cc3a9395cf09f8ea8f09d849ec3a8f09f8ea8395cc39f61615fe697a5e69cac5fc39f61f09f8ea87ec39fc3a85ac3a97e2d7e5a5c61227ef09f8ea861e697a5e69cacc3a85ff09f8ea8c3a8cea920f09f8ea87ef09d849e39f09d849ec3a9e697a5e69cac7e39f09f8ea8225ae4b8adc3a95c5f22c39fcea9e4b8adc3a9f09f8ea8c3a920392dcea927cea9277ec3a86139c3a839c39f202dc3a8f09d849e6120e4b8ad20e4b8adc3a8f09f8ea8f09d849e22272027612d207e2261cea97e61e4b8adc39f7e2222c3a87e5c2722f09d849e61c39f7e5cf09f8ea839c3a8e4b8ad5fe4b8ad5ff09f8ea85fcea961f09d849e6127c3a8e4b8ad5ff09d849ec39f7ec39f5c2727e4b8ad6122c3a8615ff09d849ee697a5e69cac2039275ccea95a39c3a9225ac3a839f09d849e61c3a9f09d849ec39f5a5f27f09d849e5cf09f8ea8c39f5ce697a5e69cac61f09d849e39c3a8e4b8ad275ac3a95fcea9e697a5e69caccea9205f5af09d849ee697a5e69cace697a5e69cac39cea9e4b8ad39205ff09f8ea85fc3a9c3a8e4b8ad61615a39c3a87e205cc39fc3a820cea927c39ff09f8ea85fc3a87ef09d849ec3a8c3a9e4b8ad5c2de697a5e69cac20f09f8ea8c3a8c3a9395f2d392d5ac3a9ac02697066733a2f2f757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757500e703000000000000ff000000000000000100000000000000208eb0314ecf609db2ffbc79b2a046c287d00c12b68abda825555f71802e1ad1f1", 10);
        assert!(studio::mint_message(CANVAS_HASH, 4, @0x0003c84fa27077a0d07ac43cb0737720830261fcaef256391ffffc70b600a7b0, utf8(x"c3a83961e4b8ad"), utf8(x"c3a9cea93939277e39e697a5e69cac277ef09f8ea82dcea9c3a8612d5f615ac3a8cea9e4b8ad78782d5a"),
            utf8(x"cea92d3927"),
            utf8(x"5fe697a5e69cac205ce697a5e69cacf09f8ea85fcea97e5fe4b8ade697a5e69cac5a61cea9f09d849e5af09f8ea8f09d849e7ef09d849ef09d849ec3a8395ac3a9e4b8adcea95c2dcea9c3a87ef09f8ea85a22e697a5e69cac2d5ce697a5e69cac61c39f205fcea95c395c5f39c3a9c3a97ee697a5e69cacc3a839c39fc3a8c39f275a5c612de4b8ad5ac3a9c3a85f39277ee4b8ad5a5ac3a9cea9f09d849e39e697a5e69cace4b8ad3920e697a5e69cac5ae697a5e69cacf09d849ec39f392d27e697a5e69cac7e5fe4b8adf09f8ea820cea95a7ef09d849ecea9e4b8ad5ce4b8adf09d849ecea9c3a85cc3a8205fc3a927272d5f3922f09d849ec39ff09d849ee4b8adc39ff09f8ea839e4b8ad27277e5c617ecea92d7ee697a5e69cacc3a9c3a8e4b8ad225a5a2df09f8ea82d617ecea9e697a5e69cac5af09d849e61e697a5e69cac5a7e22e697a5e69cac2d61202dc3a97e5a20c39f2de4b8ad7ee697a5e69cac5fc39f5c5fe4b8ade697a5e69cac61f09d849e612d225ae697a5e69cacf09d849ee4b8ad22f09d849ecea9f09f8ea87ef09d849e275f2d5f222df09d849ef09d849e5ac3a9f09d849ef09f8ea85cc3a8397e22c39f7ee4b8adc39f3922c3a92dc39f27c3a82720393939f09d849e61f09d849e27c3a9202dc39f27c39f5af09d849e7e205ac39ff09d849e22225a3961c3a8f09d849e205c20e4b8ad202722e697a5e69cac202d615f2dc3a9c39f615cf09d849ee4b8adc3a82d2227e4b8ad272dc39f61612027276127205f7ec3a83920c3a827f09d849e61cea9cea9cea95acea92dc3a85fe697a5e69cac22c39f61e697a5e69cac225fe697a5e69cac2d61205a5cc39f615ac3a9cea9395a277ec3a820c3a927c3a9e697a5e69cac22e697a5e69cac5f222dc39f27c3a85ae697a5e69cac61c3a82dc3a85fe4b8ad20cea9e4b8adc3a9c3a8c3a9e4b8adc39f617e2722275a5c5fc39f2d20f09f8ea86127c39f2761e4b8adf09f8ea8227ec39fe697a5e69cac5fcea939275af09d849e5ce4b8adf09d849e61c3a9e697a5e69cac5c2d5ff09d849e7ec3a8c3a8cea9202261c3a95a20e697a5e69cacf09f8ea8c3a839202722cea9617e5a5c5cc3a9f09d849ee4b8ad22cea939e4b8adf09d849ee4b8adf09d849e2720f09f8ea8c39f5c5cf09d849e5ccea9f09f8ea8f09f8ea827617ee4b8ad5cf09f8ea8f09d849ee697a5e69cac39f09d849e5ff09d849e5c2d7ee697a5e69cac3961cea9e4b8ad5a3939395f612720f09d849ec39fc39f61612dc3a939276127c3a9615ae4b8ad22275c5cc3a8cea9e697a5e69cacc39fc39f5fc3a9e4b8adf09f8ea85a5f22c3a9277e27cea927f09d849ec3a95cf09f8ea82de697a5e69cace4b8adf09f8ea85a7ee697a5e69cac2df09f8ea8c3a95ae4b8ad393920f09f8ea8e4b8ad5ac3a85c395f2de4b8ad5a5f7e205ff09f8ea82dc3a92761f09d849e222022e4b8ad22c39f615ccea95c5ccea9f09f8ea8f09d849ec3a9f09f8ea8e697a5e69cace697a5e69cac225f2761c39f2dcea9202761f09d849ef09f8ea85f7e5a5ccea9e4b8ade4b8ad5ac39fc39ff09f8ea8cea9617e5a7e7ec3a9e4b8ade4b8ad222d39e4b8ade697a5e69cac207ee4b8adc3a9e4b8ad5ff09d849ee4b8adc3a8e697a5e69cac20cea9f09f8ea82dc3a939e697a5e69cac27c3a85cc39f2df09d849ee4b8ade697a5e69cac20e4b8ad5f7ee697a5e69cac2dc3a822225cc39f27f09f8ea822f09f8ea85a5a2239f09f8ea8c39f61c39f5c5c20e4b8ad39c3a95ae4b8adf09f8ea82dc3a92d2d39275fe697a5e69cacf09d849e615a7ef09d849e39c39f275a2dc3a97e5ac3a8e4b8ade4b8adc3a827cea9c3a9c3a82727f09f8ea8395f39e4b8adf09d849ef09f8ea87ef09d849e20e4b8ad617e61c39f2de4b8ad20615f2d5a5c2239c3a87e5a272dc39fcea9c39f7e277ee4b8ad275c3927cea95a2222c3a9397e392de4b8ade697a5e69cac5f20f09f8ea861c3a9f09d849e39f09f8ea8e697a5e69cac39c39fe697a5e69cacc3a9f09d849ef09f8ea8275c5af09d849ecea97e7ef09f8ea8e4b8ad5a61f09f8ea839c3a95c227e5a275a615a61c3a85cc3a8615fe4b8ad5ff09f8ea85cf09d849e5c39cea961e4b8adf09d849e2d222dcea9f09f8ea8cea9615c275c5fc3a82d61c3a9202222c3a827e697a5e69cace697a5e69cace697a5e69cac2022225ce4b8adcea939cea9f09d849ef09d849e2d39c3a861f09d849e39615fc3a92de697a5e69cacc3a9e4b8ad225af09f8ea861cea95ac3a95fc39f7ee4b8ad27c3a82dc3a9f09d849ec3a92761225ae697a5e69cacf09f8ea8393939202039f09f8ea820e4b8ad61e697a5e69cac7e22cea95fcea9c3a920e697a5e69cac22c3a85c2dc39f5af09d849ef09f8ea827c39fc39ff09d849e205a27f09d849e20c39f7e61cea9c39f20275ce4b8ad22c3a861c39fe697a5e69cac227e61e4b8ade4b8ad5ae4b8ad3922c39f2039e4b8ad275c61c39fe4b8ad7ef09f8ea8cea92d20c39f39f09f8ea82039c3a82dc39ff09f8ea8c3a8205a2222f09f8ea8395a615a222dc3a8cea927397ec3a83939c3a9f09f8ea8c3a9f09f8ea85f20e697a5e69cac20c3a961c3a8e4b8ad2d39e4b8ad2d2022e697a5e69cac27cea927e697a5e69cac20e697a5e69cac5ae697a5e69cac397ee4b8ad7e2d22c39f7ecea922f09d849e61f09d849ecea9e697a5e69cac5a7ec3a8c3a8cea9f09f8ea85c5fc3a920f09f8ea85a273939e697a5e69cac5af09d849e615a205ae697a5e69cac39277e5fc39fe697a5e69cacc3a9c39f225f39f09f8ea8f09d849e5c5f395fe4b8adc3a95a395f2d5c397e5f7ef09d849e78"),
            utf8(x"697066733a2f2f75757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575"),
            true, 1000, 18446744073709551615, 4294967296)
            == x"4d4149534f4e5f4d494e545f563404000000000000000000000000000000000000000000000000000000000000cafe0003c84fa27077a0d07ac43cb0737720830261fcaef256391ffffc70b600a7b007c3a83961e4b8ad2ac3a9cea93939277e39e697a5e69cac277ef09f8ea82dcea9c3a8612d5f615ac3a8cea9e4b8ad78782d5a05cea92d3927ff0f5fe697a5e69cac205ce697a5e69cacf09f8ea85fcea97e5fe4b8ade697a5e69cac5a61cea9f09d849e5af09f8ea8f09d849e7ef09d849ef09d849ec3a8395ac3a9e4b8adcea95c2dcea9c3a87ef09f8ea85a22e697a5e69cac2d5ce697a5e69cac61c39f205fcea95c395c5f39c3a9c3a97ee697a5e69cacc3a839c39fc3a8c39f275a5c612de4b8ad5ac3a9c3a85f39277ee4b8ad5a5ac3a9cea9f09d849e39e697a5e69cace4b8ad3920e697a5e69cac5ae697a5e69cacf09d849ec39f392d27e697a5e69cac7e5fe4b8adf09f8ea820cea95a7ef09d849ecea9e4b8ad5ce4b8adf09d849ecea9c3a85cc3a8205fc3a927272d5f3922f09d849ec39ff09d849ee4b8adc39ff09f8ea839e4b8ad27277e5c617ecea92d7ee697a5e69cacc3a9c3a8e4b8ad225a5a2df09f8ea82d617ecea9e697a5e69cac5af09d849e61e697a5e69cac5a7e22e697a5e69cac2d61202dc3a97e5a20c39f2de4b8ad7ee697a5e69cac5fc39f5c5fe4b8ade697a5e69cac61f09d849e612d225ae697a5e69cacf09d849ee4b8ad22f09d849ecea9f09f8ea87ef09d849e275f2d5f222df09d849ef09d849e5ac3a9f09d849ef09f8ea85cc3a8397e22c39f7ee4b8adc39f3922c3a92dc39f27c3a82720393939f09d849e61f09d849e27c3a9202dc39f27c39f5af09d849e7e205ac39ff09d849e22225a3961c3a8f09d849e205c20e4b8ad202722e697a5e69cac202d615f2dc3a9c39f615cf09d849ee4b8adc3a82d2227e4b8ad272dc39f61612027276127205f7ec3a83920c3a827f09d849e61cea9cea9cea95acea92dc3a85fe697a5e69cac22c39f61e697a5e69cac225fe697a5e69cac2d61205a5cc39f615ac3a9cea9395a277ec3a820c3a927c3a9e697a5e69cac22e697a5e69cac5f222dc39f27c3a85ae697a5e69cac61c3a82dc3a85fe4b8ad20cea9e4b8adc3a9c3a8c3a9e4b8adc39f617e2722275a5c5fc39f2d20f09f8ea86127c39f2761e4b8adf09f8ea8227ec39fe697a5e69cac5fcea939275af09d849e5ce4b8adf09d849e61c3a9e697a5e69cac5c2d5ff09d849e7ec3a8c3a8cea9202261c3a95a20e697a5e69cacf09f8ea8c3a839202722cea9617e5a5c5cc3a9f09d849ee4b8ad22cea939e4b8adf09d849ee4b8adf09d849e2720f09f8ea8c39f5c5cf09d849e5ccea9f09f8ea8f09f8ea827617ee4b8ad5cf09f8ea8f09d849ee697a5e69cac39f09d849e5ff09d849e5c2d7ee697a5e69cac3961cea9e4b8ad5a3939395f612720f09d849ec39fc39f61612dc3a939276127c3a9615ae4b8ad22275c5cc3a8cea9e697a5e69cacc39fc39f5fc3a9e4b8adf09f8ea85a5f22c3a9277e27cea927f09d849ec3a95cf09f8ea82de697a5e69cace4b8adf09f8ea85a7ee697a5e69cac2df09f8ea8c3a95ae4b8ad393920f09f8ea8e4b8ad5ac3a85c395f2de4b8ad5a5f7e205ff09f8ea82dc3a92761f09d849e222022e4b8ad22c39f615ccea95c5ccea9f09f8ea8f09d849ec3a9f09f8ea8e697a5e69cace697a5e69cac225f2761c39f2dcea9202761f09d849ef09f8ea85f7e5a5ccea9e4b8ade4b8ad5ac39fc39ff09f8ea8cea9617e5a7e7ec3a9e4b8ade4b8ad222d39e4b8ade697a5e69cac207ee4b8adc3a9e4b8ad5ff09d849ee4b8adc3a8e697a5e69cac20cea9f09f8ea82dc3a939e697a5e69cac27c3a85cc39f2df09d849ee4b8ade697a5e69cac20e4b8ad5f7ee697a5e69cac2dc3a822225cc39f27f09f8ea822f09f8ea85a5a2239f09f8ea8c39f61c39f5c5c20e4b8ad39c3a95ae4b8adf09f8ea82dc3a92d2d39275fe697a5e69cacf09d849e615a7ef09d849e39c39f275a2dc3a97e5ac3a8e4b8ade4b8adc3a827cea9c3a9c3a82727f09f8ea8395f39e4b8adf09d849ef09f8ea87ef09d849e20e4b8ad617e61c39f2de4b8ad20615f2d5a5c2239c3a87e5a272dc39fcea9c39f7e277ee4b8ad275c3927cea95a2222c3a9397e392de4b8ade697a5e69cac5f20f09f8ea861c3a9f09d849e39f09f8ea8e697a5e69cac39c39fe697a5e69cacc3a9f09d849ef09f8ea8275c5af09d849ecea97e7ef09f8ea8e4b8ad5a61f09f8ea839c3a95c227e5a275a615a61c3a85cc3a8615fe4b8ad5ff09f8ea85cf09d849e5c39cea961e4b8adf09d849e2d222dcea9f09f8ea8cea9615c275c5fc3a82d61c3a9202222c3a827e697a5e69cace697a5e69cace697a5e69cac2022225ce4b8adcea939cea9f09d849ef09d849e2d39c3a861f09d849e39615fc3a92de697a5e69cacc3a9e4b8ad225af09f8ea861cea95ac3a95fc39f7ee4b8ad27c3a82dc3a9f09d849ec3a92761225ae697a5e69cacf09f8ea8393939202039f09f8ea820e4b8ad61e697a5e69cac7e22cea95fcea9c3a920e697a5e69cac22c3a85c2dc39f5af09d849ef09f8ea827c39fc39ff09d849e205a27f09d849e20c39f7e61cea9c39f20275ce4b8ad22c3a861c39fe697a5e69cac227e61e4b8ade4b8ad5ae4b8ad3922c39f2039e4b8ad275c61c39fe4b8ad7ef09f8ea8cea92d20c39f39f09f8ea82039c3a82dc39ff09f8ea8c3a8205a2222f09f8ea8395a615a222dc3a8cea927397ec3a83939c3a9f09f8ea8c3a9f09f8ea85f20e697a5e69cac20c3a961c3a8e4b8ad2d39e4b8ad2d2022e697a5e69cac27cea927e697a5e69cac20e697a5e69cac5ae697a5e69cac397ee4b8ad7e2d22c39f7ecea922f09d849e61f09d849ecea9e697a5e69cac5a7ec3a8c3a8cea9f09f8ea85c5fc3a920f09f8ea85a273939e697a5e69cac5af09d849e615a205ae697a5e69cac39277e5fc39fe697a5e69cacc3a9c39f225f39f09f8ea8f09d849e5c5f395fe4b8adc3a95a395f2d5c397e5f7ef09d849e788001697066733a2f2f7575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757501e803000000000000ffffffffffffffff0000000001000000208eb0314ecf609db2ffbc79b2a046c287d00c12b68abda825555f71802e1ad1f1", 11);
        assert!(studio::mint_message(CANVAS_HASH, 4, @0x000000000000000000000000000000000000000000000000000000000000a19b, utf8(x"2261c3a9f09d849e7e61e697a5e69cace697a5e69cac5f222de4b8ad222d39277ec3a961c3a8c3a8277e5c397e27e697a5e69cac61c3a9c3a8e4b8adf09f8ea8"), utf8(x"61c39fc39fc3a87e2d395a39c39fe4b8ad5fc3a9e697a5e69cacc3a82de4b8ade697a5e69cac3978cea9"),
            utf8(x"e4b8adc3a861cea9f09f8ea8c39ff09f8ea85f39c3a85fe697a5e69cac39e697a5e69cace4b8ade4b8ad27395c61c3a9f09f8ea8c3a8c3a8612d3922"),
            utf8(x"f09d849e27c3a97e20c39f5f207e395a27e697a5e69cac61c3a8c3a9c3a87e277e5af09d849e5f2d395a395ac39f20cea9392239c3a8275c5fc3a8397ef09f8ea87e5cc3a85fcea95c22395fc39f5fc39f275acea9c3a85c2d395ae697a5e69cacc39f5f39e697a5e69cac61cea922392d5cf09d849ee4b8adc39fc3a8202dc3a9cea9cea92d39f09d849ee697a5e69cacf09f8ea87ee697a5e69cac7ec3a9cea961225f3961f09f8ea8c3a85ce4b8ade4b8adcea9c39fe4b8ad7e5a7ef09f8ea85f5f5a7e22f09d849ec39f222d5a5c2027c3a8f09f8ea8c3a95ff09f8ea8c3a9e697a5e69cac5c5c5ac39f2de697a5e69cacc3a87e27f09d849ecea92dc39fe697a5e69cace697a5e69cac5f27e697a5e69cacf09d849ef09f8ea8f09f8ea85fe4b8ad7ecea95af09d849e39c3a8e4b8ad61c39fe4b8adc39fc3a8f09d849e7e7ee4b8ad61225f7e27c3a8206122c3a87e61e4b8ad27c3a85fc3a8f09f8ea8f09f8ea822e4b8ade697a5e69caccea9e697a5e69caccea9c39ff09f8ea8e697a5e69cac6139cea9cea9222d22c3a8e4b8adf09f8ea87ec3a85acea9e697a5e69cac395fe4b8adf09d849ef09f8ea861cea9e697a5e69cac20395fc39f22c3a820c3a820e697a5e69cacf09f8ea8f09f8ea87e39cea97ec39f39c3a9c3a922202dc3a85ac3a8395c615af09d849ee697a5e69cac39f09d849e5ae4b8ad615a61e4b8adc39fcea9c3a920e4b8ad5acea97ef09f8ea8cea95ccea9e4b8adf09d849ee697a5e69cac22cea9cea9c3a9c3a8f09f8ea8e4b8ade4b8ad5a3927f09d849e5a7ecea9395f5a5c5ac39f617ee697a5e69cac39c3a87e5ae4b8ad27c39f5ce697a5e69cac202d39c39f5a5c397e277e5fc39f5a617e7e5c205acea95af09d849ef09f8ea861f09d849ef09d849ee4b8adc3a8c39f5fc39ff09f8ea8275ccea95cc3a822c39f61e697a5e69cac5fe697a5e69cacf09f8ea8e4b8ad5fcea93927c3a8c3a85ff09d849ef09d849ee4b8ad615ff09f8ea8cea9f09d849e22f09d849ec3a92dc3a82d2dc39f20cea97e61272d5c2761c3a8cea9e697a5e69cac22e4b8adc3a827395acea9c39f5c2d2022c39f5a7e27e697a5e69cac22225cf09d849ec39ff09f8ea839cea9c3a8f09f8ea85a7e5cc39f20f09f8ea8c3a839c3a92d5af09d849e7ec39f27c39f27e697a5e69cac22f09f8ea8c39fc39f7ec3a8397ee697a5e69cacc3a8f09d849ec3a92de4b8ad615a5ff09d849e2d5ae4b8ade4b8adc3a9f09d849e395c2727e4b8adc3a9f09d849e39395a7ec39fcea92061f09f8ea85c27c3a9f09d849ef09d849e7e7e39f09f8ea8c3a8c3a9272d5ce697a5e69cacf09d849e5c5cc3a9f09f8ea85a227ecea97e2d2061e697a5e69cace4b8adc39f392761cea961cea920e4b8ad3939c39f227ec39fc39ff09f8ea8f09d849e5c6120c39fc3a9cea97e2d22e4b8ad5ff09d849ee4b8ad7e39225a5f22c39ff09d849e2720cea9205fe4b8ade697a5e69cac5ccea922c3a9e4b8ad61e697a5e69cac39c3a9c39f61c39f2dc39f5cc39f2022c3a839c3a927f09d849e20e4b8ad392d612d5fe697a5e69cace4b8adf09d849e275c39cea96122395a2220f09f8ea8cea9c3a9f09d849e202d7e22f09f8ea827c39fc3a82d225fe697a5e69cac222dcea9f09f8ea86122cea9cea9cea97ef09f8ea82227e697a5e69cac5c61e4b8ad61e4b8ad5af09d849e6122e4b8ade697a5e69cac5fe697a5e69cac5fcea97e277ec39f392d207e20e4b8adf09d849ee4b8ad2de4b8adc3a961cea9275ccea95ccea92d275af09f8ea8cea95a7e205c205fc3a86120cea9c3a85a7e20c3a8c3a8f09f8ea82df09f8ea8f09f8ea8c3a9205fc39f395c5a5cc3a9e697a5e69cac39c39f392261615ff09f8ea8c3a95f7e27c3a95cf09d849e20c3a82d5a27e4b8ade4b8ad5ff09f8ea839f09f8ea8f09d849e397e2d7e20cea939e697a5e69cac61392039e697a5e69cacc3a8e697a5e69caccea9c39f5ae697a5e69cac275ae697a5e69cac22222d5f5ac3a97ec39fc39f20cea9c3a8275acea9c3a92d5a61c39f7e5c2261225a39e4b8ade4b8ad5fcea9f09d849ee4b8ad227ee4b8ade4b8ad227e277e7ee697a5e69cac2dcea9e697a5e69cac2d2020f09f8ea8612d61c39f7e2d39e697a5e69cace4b8ad5a5ae4b8ad5f5cc3a95a2261c3a9e697a5e69caccea95c227ec39f22f09f8ea8c3a8e697a5e69cac20e4b8ad39e697a5e69cac22c3a9f09f8ea86122c39f5af09d849e22e4b8ad5f27e4b8ad5c2de697a5e69cac5c5fc3a8f09f8ea8e697a5e69cac20e697a5e69cac395ff09d849ec3a92dc39fcea95fc39f22f09d849ef09f8ea8e697a5e69cacc3a87ef09f8ea8205fc3a9397ec3a95ff09f8ea8e4b8adcea9e4b8ad615cf09d849e205fc39f2df09d849ec3a9276122c3a95ac39f7ee4b8adcea9f09d849ec3a861c3a87e61225a272d5ac3a9cea9f09d849e20203922c3a95acea927c3a82dc3a9392027e697a5e69cacc3a920f09d849e205f7ee4b8adc3a8e697a5e69cacc39fc3a95ae697a5e69cacf09d849e7ec3a8c3a8e697a5e69cac7ec3a9225f7e3939f09d849e5ac3a827c39fc3a92727c3a839225f222df09d849e22e697a5e69cac2227c3a85ac39fc3a95ff09f8ea839f09f8ea820f09d849ec39fe697a5e69cac277e5fcea9cea9e4b8ad275ff09f8ea8f09d849e39612d5af09f8ea85f5f5f7e5f61c3a8c3a8615f39c3a9f09d849e39c3a97ecea95fe4b8ad5f202de697a5e69caccea95acea92d5cc3a95ae697a5e69cac205ac3a8c39f61c3a83920e4b8adcea9615a39cea9cea97e5fcea9c3a9f09d849ec3a8c3a822f09d849ee4b8ad20cea9cea978617e78"),
            utf8(x"68747470733a2f2f7575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575"),
            true, 1, 4294967296, 1)
            == x"4d4149534f4e5f4d494e545f563404000000000000000000000000000000000000000000000000000000000000cafe000000000000000000000000000000000000000000000000000000000000a19b402261c3a9f09d849e7e61e697a5e69cace697a5e69cac5f222de4b8ad222d39277ec3a961c3a8c3a8277e5c397e27e697a5e69cac61c3a9c3a8e4b8adf09f8ea82a61c39fc39fc3a87e2d395a39c39fe4b8ad5fc3a9e697a5e69cacc3a82de4b8ade697a5e69cac3978cea93ce4b8adc3a861cea9f09f8ea8c39ff09f8ea85f39c3a85fe697a5e69cac39e697a5e69cace4b8ade4b8ad27395c61c3a9f09f8ea8c3a8c3a8612d3922ff0ff09d849e27c3a97e20c39f5f207e395a27e697a5e69cac61c3a8c3a9c3a87e277e5af09d849e5f2d395a395ac39f20cea9392239c3a8275c5fc3a8397ef09f8ea87e5cc3a85fcea95c22395fc39f5fc39f275acea9c3a85c2d395ae697a5e69cacc39f5f39e697a5e69cac61cea922392d5cf09d849ee4b8adc39fc3a8202dc3a9cea9cea92d39f09d849ee697a5e69cacf09f8ea87ee697a5e69cac7ec3a9cea961225f3961f09f8ea8c3a85ce4b8ade4b8adcea9c39fe4b8ad7e5a7ef09f8ea85f5f5a7e22f09d849ec39f222d5a5c2027c3a8f09f8ea8c3a95ff09f8ea8c3a9e697a5e69cac5c5c5ac39f2de697a5e69cacc3a87e27f09d849ecea92dc39fe697a5e69cace697a5e69cac5f27e697a5e69cacf09d849ef09f8ea8f09f8ea85fe4b8ad7ecea95af09d849e39c3a8e4b8ad61c39fe4b8adc39fc3a8f09d849e7e7ee4b8ad61225f7e27c3a8206122c3a87e61e4b8ad27c3a85fc3a8f09f8ea8f09f8ea822e4b8ade697a5e69caccea9e697a5e69caccea9c39ff09f8ea8e697a5e69cac6139cea9cea9222d22c3a8e4b8adf09f8ea87ec3a85acea9e697a5e69cac395fe4b8adf09d849ef09f8ea861cea9e697a5e69cac20395fc39f22c3a820c3a820e697a5e69cacf09f8ea8f09f8ea87e39cea97ec39f39c3a9c3a922202dc3a85ac3a8395c615af09d849ee697a5e69cac39f09d849e5ae4b8ad615a61e4b8adc39fcea9c3a920e4b8ad5acea97ef09f8ea8cea95ccea9e4b8adf09d849ee697a5e69cac22cea9cea9c3a9c3a8f09f8ea8e4b8ade4b8ad5a3927f09d849e5a7ecea9395f5a5c5ac39f617ee697a5e69cac39c3a87e5ae4b8ad27c39f5ce697a5e69cac202d39c39f5a5c397e277e5fc39f5a617e7e5c205acea95af09d849ef09f8ea861f09d849ef09d849ee4b8adc3a8c39f5fc39ff09f8ea8275ccea95cc3a822c39f61e697a5e69cac5fe697a5e69cacf09f8ea8e4b8ad5fcea93927c3a8c3a85ff09d849ef09d849ee4b8ad615ff09f8ea8cea9f09d849e22f09d849ec3a92dc3a82d2dc39f20cea97e61272d5c2761c3a8cea9e697a5e69cac22e4b8adc3a827395acea9c39f5c2d2022c39f5a7e27e697a5e69cac22225cf09d849ec39ff09f8ea839cea9c3a8f09f8ea85a7e5cc39f20f09f8ea8c3a839c3a92d5af09d849e7ec39f27c39f27e697a5e69cac22f09f8ea8c39fc39f7ec3a8397ee697a5e69cacc3a8f09d849ec3a92de4b8ad615a5ff09d849e2d5ae4b8ade4b8adc3a9f09d849e395c2727e4b8adc3a9f09d849e39395a7ec39fcea92061f09f8ea85c27c3a9f09d849ef09d849e7e7e39f09f8ea8c3a8c3a9272d5ce697a5e69cacf09d849e5c5cc3a9f09f8ea85a227ecea97e2d2061e697a5e69cace4b8adc39f392761cea961cea920e4b8ad3939c39f227ec39fc39ff09f8ea8f09d849e5c6120c39fc3a9cea97e2d22e4b8ad5ff09d849ee4b8ad7e39225a5f22c39ff09d849e2720cea9205fe4b8ade697a5e69cac5ccea922c3a9e4b8ad61e697a5e69cac39c3a9c39f61c39f2dc39f5cc39f2022c3a839c3a927f09d849e20e4b8ad392d612d5fe697a5e69cace4b8adf09d849e275c39cea96122395a2220f09f8ea8cea9c3a9f09d849e202d7e22f09f8ea827c39fc3a82d225fe697a5e69cac222dcea9f09f8ea86122cea9cea9cea97ef09f8ea82227e697a5e69cac5c61e4b8ad61e4b8ad5af09d849e6122e4b8ade697a5e69cac5fe697a5e69cac5fcea97e277ec39f392d207e20e4b8adf09d849ee4b8ad2de4b8adc3a961cea9275ccea95ccea92d275af09f8ea8cea95a7e205c205fc3a86120cea9c3a85a7e20c3a8c3a8f09f8ea82df09f8ea8f09f8ea8c3a9205fc39f395c5a5cc3a9e697a5e69cac39c39f392261615ff09f8ea8c3a95f7e27c3a95cf09d849e20c3a82d5a27e4b8ade4b8ad5ff09f8ea839f09f8ea8f09d849e397e2d7e20cea939e697a5e69cac61392039e697a5e69cacc3a8e697a5e69caccea9c39f5ae697a5e69cac275ae697a5e69cac22222d5f5ac3a97ec39fc39f20cea9c3a8275acea9c3a92d5a61c39f7e5c2261225a39e4b8ade4b8ad5fcea9f09d849ee4b8ad227ee4b8ade4b8ad227e277e7ee697a5e69cac2dcea9e697a5e69cac2d2020f09f8ea8612d61c39f7e2d39e697a5e69cace4b8ad5a5ae4b8ad5f5cc3a95a2261c3a9e697a5e69caccea95c227ec39f22f09f8ea8c3a8e697a5e69cac20e4b8ad39e697a5e69cac22c3a9f09f8ea86122c39f5af09d849e22e4b8ad5f27e4b8ad5c2de697a5e69cac5c5fc3a8f09f8ea8e697a5e69cac20e697a5e69cac395ff09d849ec3a92dc39fcea95fc39f22f09d849ef09f8ea8e697a5e69cacc3a87ef09f8ea8205fc3a9397ec3a95ff09f8ea8e4b8adcea9e4b8ad615cf09d849e205fc39f2df09d849ec3a9276122c3a95ac39f7ee4b8adcea9f09d849ec3a861c3a87e61225a272d5ac3a9cea9f09d849e20203922c3a95acea927c3a82dc3a9392027e697a5e69cacc3a920f09d849e205f7ee4b8adc3a8e697a5e69cacc39fc3a95ae697a5e69cacf09d849e7ec3a8c3a8e697a5e69cac7ec3a9225f7e3939f09d849e5ac3a827c39fc3a92727c3a839225f222df09d849e22e697a5e69cac2227c3a85ac39fc3a95ff09f8ea839f09f8ea820f09d849ec39fe697a5e69cac277e5fcea9cea9e4b8ad275ff09f8ea8f09d849e39612d5af09f8ea85f5f5f7e5f61c3a8c3a8615f39c3a9f09d849e39c3a97ecea95fe4b8ad5f202de697a5e69caccea95acea92d5cc3a95ae697a5e69cac205ac3a8c39f61c3a83920e4b8adcea9615a39cea9cea97e5fcea9c3a9f09d849ec3a8c3a822f09d849ee4b8ad20cea9cea978617e78ff0368747470733a2f2f757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757575757501010000000000000000000000010000000100000000000000208eb0314ecf609db2ffbc79b2a046c287d00c12b68abda825555f71802e1ad1f1", 12);
    }

    #[test]
    fun d03_python_edit_bytes_match_move() {
        assert!(studio::edit_message(CANVAS_HASH, 1, @0xffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff, @0xffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff, 128,
            utf8(x"5f"),
            utf8(x""),
            utf8(x"68747470733a2f2f65"), 14281531245756851616, 127)
            == x"4d4149534f4e5f454449545f563301000000000000000000000000000000000000000000000000000000000000cafeffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff8000000000000000015f000968747470733a2f2f65a0a5fa4f003132c67f00000000000000208eb0314ecf609db2ffbc79b2a046c287d00c12b68abda825555f71802e1ad1f1", 13);
        assert!(studio::edit_message(CANVAS_HASH, 255, @0xffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff, @0x006c882b319627055366b9ad72a8e4bcae9599cce542d29ae5387e327c734681, 65535,
            utf8(x"20f09d849ec39f5a7ee697a5e69cacc3a8cea9f09d849ee4b8ad22f09f8ea87e22f09d849ecea92722f09d849ee4b8ad7ecea95fcea927275f6161c3a8225ff09d849ef09f8ea85a2dcea9f09f8ea87ec39ff09d849e5cf09d849ee697a5e69cacf09d849e39e4b8ad5ac39f39c3a9f09f8ea85fc3a822cea92d39f09f8ea839"),
            utf8(x"225ae697a5e69cac5f61c39ff09f8ea8e697a5e69cacc39f2761c3a85fe4b8ad5ae4b8adf09f8ea8e4b8ad61275f202d2d6139e697a5e69cac2061f09f8ea82227f09d849ee697a5e69cacc3a92d27cea9c39ff09d849ec3a95a3939225fc39ff09d849e5f61612dc3a85ac39f5cc39f227e61276139f09d849ef09d849e5a20277ecea9e4b8adc3a8c3a85c61f09d849e2d2de4b8adf09f8ea8e4b8ad61227ee697a5e69cacf09d849ec3a8c39f22c39fcea9275f5af09f8ea85fc39fc39f22f09f8ea85acea920c39fc3a8e4b8adcea92220c3a85ce4b8ad5a7e61f09d849e222df09d849e20f09f8ea85a39cea9c39f275c7ee4b8ad7e5fe4b8ad27c3a85ff09f8ea8f09d849ef09f8ea8cea9e697a5e69cac7ec3a95a61c3a8f09d849ef09d849e20f09f8ea8cea922227e5ce4b8adc3a8c39fc3a8c3a8e697a5e69cacf09f8ea85ae697a5e69cac5c277e612027612dc3a9e697a5e69cacc3a922e697a5e69cacc3a9e4b8ade4b8ad205cc3a861227e20392df09f8ea8f09d849e5f275cf09f8ea85cc3a9cea9e697a5e69caccea92061f09d849e27275a27c3a9272dc3a939613939c39f225f277ecea93922f09d849ef09d849e7ef09d849e5acea9e4b8adf09f8ea8f09d849e615a22e4b8ad5acea927c3a97ef09f8ea85a5ff09f8ea82df09f8ea8c39ff09d849ec3a9396139e4b8ad61f09d849e392022c3a85ae4b8ad5cf09d849e2de697a5e69cac22e4b8ad5ae4b8ade4b8adf09f8ea8612d205fe4b8adf09d849ee4b8adc3a95c39e4b8ade697a5e69caccea9c39fcea95f5ccea927c3a8cea97e5a5cf09d849e27e697a5e69cacf09d849e3927e4b8adc3a927f09d849ef09d849e5c222d5a5ac3a820205ae697a5e69cac5f7e2d205f7e617e7ec39fc3a9c3a9f09f8ea85f275f5cc3a95ff09f8ea85cf09d849ef09f8ea8e4b8ade697a5e69cac27f09d849e20cea9275fc39ff09f8ea82d2d7e7ecea9e4b8ad5a223927225fcea95c27f09f8ea827cea9c3a822e697a5e69cacf09d849ecea9617ec3a95a2d20c39f5c397e5f5c2222222061f09d849e222739c3a8e4b8ad275ccea9e697a5e69cac61c3a9f09f8ea8e697a5e69cac7e5f5f2727277e5fc39f5a5f225fc3a87ee697a5e69cac2d5ce697a5e69cac7ef09f8ea8392727c3a9f09f8ea839e4b8ad2dcea95f616127202761205a61c39f5a205cc3a8275ce697a5e69cac5ae697a5e69cacc3a9c3a92df09d849ec3a9c3a92d395a5a5cc3a92df09d849e5ac39f5a5f7ef09d849e5fc39fc3a85f612d39f09f8ea85ae697a5e69cac5a2d2dc3a97e615a5fc39f7e27e4b8ade697a5e69cac395c5c5f5cc3a8c39f2d39c39fc3a85f2727273961c3a8e697a5e69cac22f09d849e7e2d5cf09f8ea8c3a86161e4b8ad5ac3a9f09f8ea85acea9e697a5e69cac7ec3a861cea9395ac39f275a5af09d849e5acea9e4b8ad20f09f8ea8c39f22c3a9c39f5a7ec3a95f61e697a5e69cace697a5e69cac27e697a5e69cac5cf09d849ec3a961f09f8ea85ff09d849e272dc39f5ac39f7e61c3a8c3a920e697a5e69cac61cea9e697a5e69cac5ff09d849e5fc39f2df09f8ea85cf09d849e27e697a5e69cac61c3a9c3a95f2d222d3922c3a87ef09d849ee697a5e69cac7ec3a9cea920e4b8ad20c3a82de4b8ad39c3a839c39f2d5c5f7ec39ff09d849e2d275ae697a5e69cacf09f8ea85c61f09f8ea85f7ec39fc3a87e2239c3a97e5c5f7ef09f8ea8cea97ef09d849ee4b8adc3a9c3a8e4b8ad27f09d849e2d22392d5f61cea92d2061275ccea95c5a5f39c3a820cea9c39f20f09f8ea8392dc3a8392d7e5ac3a820e4b8ad222dcea922f09d849ee4b8ad6161c39ff09d849ec3a92020c3a97e61f09d849e5c2727c39f20f09d849e5a27395af09f8ea85ac3a9f09d849e22c39f7ee4b8ad7e2d5cc3a85a6161205a7ec39f2df09d849e5a7ec3a95ccea9e4b8adc3a82dc39fcea97ec3a8f09f8ea8c3a920e697a5e69cac7e20c3a9e4b8ad5c5f5ae697a5e69cacf09f8ea82261e697a5e69cac39c39fe4b8adf09f8ea87e2d5c5c612720c39f5f7ec3a95a39c39f2d2020c3a97ef09d849ee697a5e69cacc3a9cea95a61225a225a3920c3a939c39f22c3a8f09d849ecea95f5fe4b8ade4b8ad222dcea927e4b8ad5fcea95c2d39f09f8ea87e39e4b8ad392dcea9612d392de4b8ade4b8adf09f8ea87ef09f8ea8e4b8ad5af09d849ecea9397e5c27f09f8ea8c39ff09f8ea85f392d5fcea9c3a8c3a92de4b8ad392dcea9c39fe697a5e69cacc39f205a61c3a9205ce4b8ad225fcea9395fe697a5e69cac7ef09d849e5ac3a861f09d849ef09d849ec39fc3a85a2dc39f5ff09d849e5cc3a820275a5af09d849e27c3a827c39f5cf09d849e5a5c5fc3a9c3a8c39f2d2d2dc3a8f09d849ec3a920e4b8ad5a5a2dcea9222022e4b8adf09f8ea827c3a8f09f8ea8c39fcea95fcea9c3a9cea927cea9617ec39ff09f8ea85fc39fc39fc3a8f09d849ee4b8adf09f8ea8f09d849e5fc3a8207ef09d849e22e4b8ad27f09f8ea8f09f8ea87ee697a5e69cace697a5e69cacc3a9f09f8ea8225f61f09f8ea8e4b8ad2239f09d849e225af09d849e27395a2d2239e697a5e69cacf09f8ea8f09d849e2df09f8ea8c3a8c3a87ec3a9e697a5e69cace697a5e69cac27e697a5e69cac5a205f205fc39f39f09f8ea8c39f2dc3a939e4b8adc3a87ec3a9c3a9c3a920f09d849ec3a97e615cf09f8ea8c3a82739cea95c5f39cea9f09f8ea820612020397e7e61c3a8e697a5e69cac61e697a5e69cac5a2d225fcea9cea9e697a5e69cacf09f8ea8615ac3a8c39ff09d849e2d27f09f8ea85af09d849e5f61e4b8ad39c39f22e697a5e69cac272d395a39c3a8"),
            utf8(x"68747470733a2f2f656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565"), 256, 1)
            == x"4d4149534f4e5f454449545f5633ff000000000000000000000000000000000000000000000000000000000000cafeffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff006c882b319627055366b9ad72a8e4bcae9599cce542d29ae5387e327c734681ffff000000000000800120f09d849ec39f5a7ee697a5e69cacc3a8cea9f09d849ee4b8ad22f09f8ea87e22f09d849ecea92722f09d849ee4b8ad7ecea95fcea927275f6161c3a8225ff09d849ef09f8ea85a2dcea9f09f8ea87ec39ff09d849e5cf09d849ee697a5e69cacf09d849e39e4b8ad5ac39f39c3a9f09f8ea85fc3a822cea92d39f09f8ea8398010225ae697a5e69cac5f61c39ff09f8ea8e697a5e69cacc39f2761c3a85fe4b8ad5ae4b8adf09f8ea8e4b8ad61275f202d2d6139e697a5e69cac2061f09f8ea82227f09d849ee697a5e69cacc3a92d27cea9c39ff09d849ec3a95a3939225fc39ff09d849e5f61612dc3a85ac39f5cc39f227e61276139f09d849ef09d849e5a20277ecea9e4b8adc3a8c3a85c61f09d849e2d2de4b8adf09f8ea8e4b8ad61227ee697a5e69cacf09d849ec3a8c39f22c39fcea9275f5af09f8ea85fc39fc39f22f09f8ea85acea920c39fc3a8e4b8adcea92220c3a85ce4b8ad5a7e61f09d849e222df09d849e20f09f8ea85a39cea9c39f275c7ee4b8ad7e5fe4b8ad27c3a85ff09f8ea8f09d849ef09f8ea8cea9e697a5e69cac7ec3a95a61c3a8f09d849ef09d849e20f09f8ea8cea922227e5ce4b8adc3a8c39fc3a8c3a8e697a5e69cacf09f8ea85ae697a5e69cac5c277e612027612dc3a9e697a5e69cacc3a922e697a5e69cacc3a9e4b8ade4b8ad205cc3a861227e20392df09f8ea8f09d849e5f275cf09f8ea85cc3a9cea9e697a5e69caccea92061f09d849e27275a27c3a9272dc3a939613939c39f225f277ecea93922f09d849ef09d849e7ef09d849e5acea9e4b8adf09f8ea8f09d849e615a22e4b8ad5acea927c3a97ef09f8ea85a5ff09f8ea82df09f8ea8c39ff09d849ec3a9396139e4b8ad61f09d849e392022c3a85ae4b8ad5cf09d849e2de697a5e69cac22e4b8ad5ae4b8ade4b8adf09f8ea8612d205fe4b8adf09d849ee4b8adc3a95c39e4b8ade697a5e69caccea9c39fcea95f5ccea927c3a8cea97e5a5cf09d849e27e697a5e69cacf09d849e3927e4b8adc3a927f09d849ef09d849e5c222d5a5ac3a820205ae697a5e69cac5f7e2d205f7e617e7ec39fc3a9c3a9f09f8ea85f275f5cc3a95ff09f8ea85cf09d849ef09f8ea8e4b8ade697a5e69cac27f09d849e20cea9275fc39ff09f8ea82d2d7e7ecea9e4b8ad5a223927225fcea95c27f09f8ea827cea9c3a822e697a5e69cacf09d849ecea9617ec3a95a2d20c39f5c397e5f5c2222222061f09d849e222739c3a8e4b8ad275ccea9e697a5e69cac61c3a9f09f8ea8e697a5e69cac7e5f5f2727277e5fc39f5a5f225fc3a87ee697a5e69cac2d5ce697a5e69cac7ef09f8ea8392727c3a9f09f8ea839e4b8ad2dcea95f616127202761205a61c39f5a205cc3a8275ce697a5e69cac5ae697a5e69cacc3a9c3a92df09d849ec3a9c3a92d395a5a5cc3a92df09d849e5ac39f5a5f7ef09d849e5fc39fc3a85f612d39f09f8ea85ae697a5e69cac5a2d2dc3a97e615a5fc39f7e27e4b8ade697a5e69cac395c5c5f5cc3a8c39f2d39c39fc3a85f2727273961c3a8e697a5e69cac22f09d849e7e2d5cf09f8ea8c3a86161e4b8ad5ac3a9f09f8ea85acea9e697a5e69cac7ec3a861cea9395ac39f275a5af09d849e5acea9e4b8ad20f09f8ea8c39f22c3a9c39f5a7ec3a95f61e697a5e69cace697a5e69cac27e697a5e69cac5cf09d849ec3a961f09f8ea85ff09d849e272dc39f5ac39f7e61c3a8c3a920e697a5e69cac61cea9e697a5e69cac5ff09d849e5fc39f2df09f8ea85cf09d849e27e697a5e69cac61c3a9c3a95f2d222d3922c3a87ef09d849ee697a5e69cac7ec3a9cea920e4b8ad20c3a82de4b8ad39c3a839c39f2d5c5f7ec39ff09d849e2d275ae697a5e69cacf09f8ea85c61f09f8ea85f7ec39fc3a87e2239c3a97e5c5f7ef09f8ea8cea97ef09d849ee4b8adc3a9c3a8e4b8ad27f09d849e2d22392d5f61cea92d2061275ccea95c5a5f39c3a820cea9c39f20f09f8ea8392dc3a8392d7e5ac3a820e4b8ad222dcea922f09d849ee4b8ad6161c39ff09d849ec3a92020c3a97e61f09d849e5c2727c39f20f09d849e5a27395af09f8ea85ac3a9f09d849e22c39f7ee4b8ad7e2d5cc3a85a6161205a7ec39f2df09d849e5a7ec3a95ccea9e4b8adc3a82dc39fcea97ec3a8f09f8ea8c3a920e697a5e69cac7e20c3a9e4b8ad5c5f5ae697a5e69cacf09f8ea82261e697a5e69cac39c39fe4b8adf09f8ea87e2d5c5c612720c39f5f7ec3a95a39c39f2d2020c3a97ef09d849ee697a5e69cacc3a9cea95a61225a225a3920c3a939c39f22c3a8f09d849ecea95f5fe4b8ade4b8ad222dcea927e4b8ad5fcea95c2d39f09f8ea87e39e4b8ad392dcea9612d392de4b8ade4b8adf09f8ea87ef09f8ea8e4b8ad5af09d849ecea9397e5c27f09f8ea8c39ff09f8ea85f392d5fcea9c3a8c3a92de4b8ad392dcea9c39fe697a5e69cacc39f205a61c3a9205ce4b8ad225fcea9395fe697a5e69cac7ef09d849e5ac3a861f09d849ef09d849ec39fc3a85a2dc39f5ff09d849e5cc3a820275a5af09d849e27c3a827c39f5cf09d849e5a5c5fc3a9c3a8c39f2d2d2dc3a8f09d849ec3a920e4b8ad5a5a2dcea9222022e4b8adf09f8ea827c3a8f09f8ea8c39fcea95fcea9c3a9cea927cea9617ec39ff09f8ea85fc39fc39fc3a8f09d849ee4b8adf09f8ea8f09d849e5fc3a8207ef09d849e22e4b8ad27f09f8ea8f09f8ea87ee697a5e69cace697a5e69cacc3a9f09f8ea8225f61f09f8ea8e4b8ad2239f09d849e225af09d849e27395a2d2239e697a5e69cacf09f8ea8f09d849e2df09f8ea8c3a8c3a87ec3a9e697a5e69cace697a5e69cac27e697a5e69cac5a205f205fc39f39f09f8ea8c39f2dc3a939e4b8adc3a87ec3a9c3a9c3a920f09d849ec3a97e615cf09f8ea8c3a82739cea95c5f39cea9f09f8ea820612020397e7e61c3a8e697a5e69cac61e697a5e69cac5a2d225fcea9cea9e697a5e69cacf09f8ea8615ac3a8c39ff09d849e2d27f09f8ea85af09d849e5f61e4b8ad39c39f22e697a5e69cac272d395a39c3a8800468747470733a2f2f65656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656500010000000000000100000000000000208eb0314ecf609db2ffbc79b2a046c287d00c12b68abda825555f71802e1ad1f1", 14);
        assert!(studio::edit_message(CANVAS_HASH, 2, @0xffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff, @0xffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff, 1,
            utf8(x"61c3a9e4b8adc3a8e4b8adcea9222022c3a87e61c39ff09d849e39e4b8adcea9272d7ecea92d5f39612d395ff09f8ea8397e7e39cea95cc3a8f09f8ea8f09d849e5ff09d849ee4b8ad2d61c39f39f09d849ef09d849e5a7e39cea9c39f2dc3a92727e697a5e69cacc39f2d20272727cea9e697a5e69cace4b8ade4b8ad5a78"),
            utf8(x"2d5c2d2d2761207ef09f8ea8e697a5e69cacc39fc3a87ee4b8ade4b8adcea92d7e22e697a5e69cac202dcea9395af09f8ea8c3a8c3a8f09f8ea8c3a8c3a8f09d849ef09d849ee4b8adc3a85ce697a5e69cac272dc3a95c22275af09d849e27f09d849e39c3a939c39f2de4b8adcea961205cf09d849ec3a85a275a3939277878"),
            utf8(x"68747470733a2f2f6565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565"), 65535, 4294967296)
            == x"4d4149534f4e5f454449545f563302000000000000000000000000000000000000000000000000000000000000cafeffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff01000000000000007f61c3a9e4b8adc3a8e4b8adcea9222022c3a87e61c39ff09d849e39e4b8adcea9272d7ecea92d5f39612d395ff09f8ea8397e7e39cea95cc3a8f09f8ea8f09d849e5ff09d849ee4b8ad2d61c39f39f09d849ef09d849e5a7e39cea9c39f2dc3a92727e697a5e69cacc39f2d20272727cea9e697a5e69cace4b8ade4b8ad5a7880012d5c2d2d2761207ef09f8ea8e697a5e69cacc39fc3a87ee4b8ade4b8adcea92d7e22e697a5e69cac202dcea9395af09f8ea8c3a8c3a8f09f8ea8c3a8c3a8f09d849ef09d849ee4b8adc3a85ce697a5e69cac272dc3a95c22275af09d849e27f09d849e39c3a939c39f2de4b8adcea961205cf09d849ec3a85a275a39392778787f68747470733a2f2f6565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565ffff0000000000000000000001000000208eb0314ecf609db2ffbc79b2a046c287d00c12b68abda825555f71802e1ad1f1", 15);
        assert!(studio::edit_message(CANVAS_HASH, 4, @0xffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff, @0xffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff, 128,
            utf8(x"cea9cea9395c615ccea939cea92727222d5a2de697a5e69cac5a275af09f8ea8f09f8ea82de697a5e69cac5f27e4b8adc39f6127e4b8ad205fe4b8ad"),
            utf8(x"c3a95cc3a8e4b8adc39fc3a9f09f8ea820e697a5e69cac20205cf09f8ea827c39f395ce4b8ad5c612761f09f8ea8c3a8c3a920275acea9c39ff09f8ea8e697a5e69cac5fcea92d277e5c5ff09f8ea8c3a9395cf09d849ec3a8c3a9cea961c3a9c3a92739cea9615ac3a920615cf09f8ea8c39f395af09d849ec3a9f09f8ea8f09f8ea82020225cc39f27202720e4b8adf09f8ea820e4b8adf09f8ea822c3a839c3a9c3a9e4b8adcea9225c5c5f61f09d849e39c39f2739c3a95f7ef09d849ec3a9222dc3a95c7e7e27e697a5e69cace697a5e69cace4b8ade4b8ade4b8ade4b8ad22617ec39f5ac39fc3a95a5a2d2dc3a9c3a85c61e4b8ad225f61e697a5e69cacc3a922f09f8ea8c3a827c39fc39fe4b8ade697a5e69cac2227e697a5e69cac5f222dc39fc3a822c39fc3a939e697a5e69cac5c39c3a9c3a9c3a8c39f2720f09f8ea8e4b8adcea95a3920f09d849ee4b8adcea9275ff09f8ea8c3a8c3a95ae4b8ad6139f09f8ea8f09d849e5fe4b8ad5ae4b8adf09f8ea85a227ec39fe697a5e69cacf09d849e5cc39f3961e4b8ad275c5c22e697a5e69cacc3a839c3a861cea9e697a5e69caccea939e697a5e69cac397e22c3a82022f09d849e615af09f8ea839f09f8ea861f09f8ea85ce4b8ad5c5acea95a5f5ac3a85c3927cea9f09f8ea8f09d849e5f61f09d849ef09d849ec3a8cea92d2d5c61e4b8ad20c3a8e697a5e69cac2722cea9c3a8272d5cf09d849e5c5a225cf09d849e205c5ac3a9c3a8c3a827f09f8ea861202d275ccea97e2020f09f8ea83920c39f2d2df09d849e7ecea96139c3a85fc39f61e697a5e69cac5a615a2027f09f8ea8"),
            utf8(x"61723a2f2f656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565"), 127, 4294967296)
            == x"4d4149534f4e5f454449545f563304000000000000000000000000000000000000000000000000000000000000cafeffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff80000000000000003ccea9cea9395c615ccea939cea92727222d5a2de697a5e69cac5a275af09f8ea8f09f8ea82de697a5e69cac5f27e4b8adc39f6127e4b8ad205fe4b8add804c3a95cc3a8e4b8adc39fc3a9f09f8ea820e697a5e69cac20205cf09f8ea827c39f395ce4b8ad5c612761f09f8ea8c3a8c3a920275acea9c39ff09f8ea8e697a5e69cac5fcea92d277e5c5ff09f8ea8c3a9395cf09d849ec3a8c3a9cea961c3a9c3a92739cea9615ac3a920615cf09f8ea8c39f395af09d849ec3a9f09f8ea8f09f8ea82020225cc39f27202720e4b8adf09f8ea820e4b8adf09f8ea822c3a839c3a9c3a9e4b8adcea9225c5c5f61f09d849e39c39f2739c3a95f7ef09d849ec3a9222dc3a95c7e7e27e697a5e69cace697a5e69cace4b8ade4b8ade4b8ade4b8ad22617ec39f5ac39fc3a95a5a2d2dc3a9c3a85c61e4b8ad225f61e697a5e69cacc3a922f09f8ea8c3a827c39fc39fe4b8ade697a5e69cac2227e697a5e69cac5f222dc39fc3a822c39fc3a939e697a5e69cac5c39c3a9c3a9c3a8c39f2720f09f8ea8e4b8adcea95a3920f09d849ee4b8adcea9275ff09f8ea8c3a8c3a95ae4b8ad6139f09f8ea8f09d849e5fe4b8ad5ae4b8adf09f8ea85a227ec39fe697a5e69cacf09d849e5cc39f3961e4b8ad275c5c22e697a5e69cacc3a839c3a861cea9e697a5e69caccea939e697a5e69cac397e22c3a82022f09d849e615af09f8ea839f09f8ea861f09f8ea85ce4b8ad5c5acea95a5f5ac3a85c3927cea9f09f8ea8f09d849e5f61f09d849ef09d849ec3a8cea92d2d5c61e4b8ad20c3a8e697a5e69cac2722cea9c3a8272d5cf09d849e5c5a225cf09d849e205c5ac3a9c3a8c3a827f09f8ea861202d275ccea97e2020f09f8ea83920c39f2d2df09d849e7ecea96139c3a85fc39f61e697a5e69cac5a615a2027f09f8ea8800161723a2f2f6565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565656565657f000000000000000000000001000000208eb0314ecf609db2ffbc79b2a046c287d00c12b68abda825555f71802e1ad1f1", 16);
        assert!(studio::edit_message(CANVAS_HASH, 1, @0x000000000000000000000000000000000000000000000000000000000000f289, @0x0085e8f1a8f7c7417cae9c0e5d5855ad2763f7af37ee4ff8ed0048db0deb5956, 65535,
            utf8(x"c3a9"),
            utf8(x"39"),
            utf8(x"61723a2f2f6565656565"), 100000000, 4251090449324522575)
            == x"4d4149534f4e5f454449545f563301000000000000000000000000000000000000000000000000000000000000cafe000000000000000000000000000000000000000000000000000000000000f2890085e8f1a8f7c7417cae9c0e5d5855ad2763f7af37ee4ff8ed0048db0deb5956ffff00000000000002c3a901390a61723a2f2f656565656500e1f505000000004f3c0b8c3de8fe3a208eb0314ecf609db2ffbc79b2a046c287d00c12b68abda825555f71802e1ad1f1", 17);
    }

    // chain.sign_start(...) con chiave di prova, rete testnet (2), contratto 0xcafe, APT a 5 $
    const CHAIN_PY_PUBKEY: vector<u8> = x"79b5562e8fe654f94078b112e8a98ba7901f853ae695bed7e0e3910bad049664";
    const CHAIN_PY_COMMISSION: vector<u8> = b"w-afe327fc24510cbc6b015d3b2895d2c773e8ef48";
    const CHAIN_PY_START_FEE: u64 = 20000000;
    const CHAIN_PY_EXPIRES: u64 = 1800000300;
    const CHAIN_PY_START_SIG: vector<u8> = x"02d4edd1bfc1eb622130be75adf05c247c1232a02f34d6c1fdf4f0f9f4faa34deaa95c36d885bc2124467d52b75be230cac68f1b052a8259eaf1e6ece12f8f02";
    const CHAIN_PY_ARTWORK: vector<u8> = b"Zx-4_IPagzY1";
    const CHAIN_PY_NAME: vector<u8> = x"4c27c3a974c3a920c3a0204e61706c657320e2809420e697a5e69cac20f09f8ea8";
    const CHAIN_PY_DESC: vector<u8> = x"5061696e7465642062792047696f74746f2e0a5365636f6e64206c696e653a20c3a82c20c39f2c20cea92e";
    const CHAIN_PY_URI: vector<u8> = b"https://maisonapt.app/api/meta?id=Zx-4_IPagzY1";
    const CHAIN_PY_ROYALTY: u64 = 750;
    const CHAIN_PY_MINT_FEE: u64 = 40000000;
    const CHAIN_PY_MINT_SIG: vector<u8> = x"c7d78b22e756e1a7b196059809e982552c984f326e02f4087eb5731c1dfbb9b5895e6aef8309ab9a1154b08426dd4d9947a0c4ec38c5c5dc6c3261d6e1b85a0b";
    const CHAIN_PY_FOUNDER_URI: vector<u8> = b"https://maisonapt.app/api/meta?id=Founder_0001";
    const CHAIN_PY_FOUNDER_SIG: vector<u8> = x"331ba71fc18a60832143972803b454e00a015a119da6091f0c2f0eafceb4c3877e26d57791ca170335d5b4728d3868eb2dec77e1cd326b1de547921eba015a05";

    // Rete di prova (2 = testnet), ora 1.800.000.000, chiave del sito = quella fissa usata dal generatore.
    fun chain_py_setup(fx: &signer, publisher: &signer, chain: u8) {
        timestamp::set_time_has_started_for_testing(fx);
        timestamp::update_global_time_for_test_secs(1800000000);
        chain_id::initialize_for_test(fx, chain);
        account::create_account_for_test(signer::address_of(publisher));
        studio::init_for_test(publisher);
        studio::set_signer_key(publisher, CHAIN_PY_PUBKEY);
        fund(@0x123, 100000000);
    }

    // [OK-8] Versione 3: le firme CHAIN_PY_*_SIG del conio sono rigenerate con mint.mint_message (stessi dati di
    // chain.py); l'ordine degli argomenti di chain.py lo controllano t_paid e t_edit, la prova vera è la testnet.
    // In origine: chain.py da capo a fondo: funzione, ordine degli argomenti e firme che il sito consegna al wallet
    // (sign_start, sign_mint) entrano nel contratto così come sono. Inizio lavoro pagato (0,2 APT), opera
    // coniata e legata alla sua commissione (0,4 APT, royalty 7,5% + 2,5%), opera Founder gratuita senza
    // commissione. Titolo e descrizione con accenti, ideogrammi, emoji e un a capo.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    fun d13_chain_py_transactions_accepted_as_they_are(fx: &signer, publisher: &signer, user: &signer) {
        chain_py_setup(fx, publisher, 2);
        studio::start_work(user, s(CHAIN_PY_COMMISSION), CHAIN_PY_START_FEE, CHAIN_PY_EXPIRES, CHAIN_PY_START_SIG);
        assert!(studio::work_paid(s(CHAIN_PY_COMMISSION)) == option::some(@0x123), 0);
        studio::mint(user, CANVAS, s(CHAIN_PY_ARTWORK), s(CHAIN_PY_COMMISSION), s(CHAIN_PY_NAME), s(CHAIN_PY_DESC),
            s(CHAIN_PY_URI), true, CHAIN_PY_ROYALTY, CHAIN_PY_MINT_FEE, CHAIN_PY_EXPIRES, CHAIN_PY_MINT_SIG);
        studio::mint(user, CANVAS, s(b"Founder_0001"), s(b""), s(b"Founder #1"), s(b""), s(CHAIN_PY_FOUNDER_URI),
            false, 0, 0, CHAIN_PY_EXPIRES, CHAIN_PY_FOUNDER_SIG);
        let tok = *option::borrow(&studio::token_of(s(CHAIN_PY_ARTWORK)));
        assert!(object::owner(obj(tok)) == @0x123, 1);
        assert!(event::was_event_emitted(&studio::minted_event(
            tok, s(CHAIN_PY_ARTWORK), s(CHAIN_PY_COMMISSION), @0x123, true, CHAIN_PY_ROYALTY, CHAIN_PY_MINT_FEE)), 2);
        let (_, creator, maison_bps, creator_bps, _) = studio::royalty_info(s(CHAIN_PY_ARTWORK));
        assert!(creator == @0x123 && maison_bps == 250 && creator_bps == 750, 3);
        let (_, _, state) = studio::commission_info(s(CHAIN_PY_COMMISSION));
        assert!(state == 1, 4);
        assert!(option::is_some(&studio::token_of(s(b"Founder_0001"))), 5);
        assert!(bal(@maison) == 60000000 && bal(@0x123) == 40000000, 6);
    }

    // La stessa firma d'inizio lavoro prodotta da chain.py per la testnet (2) non vale in mainnet (1)...
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 3, location = maison::studio)]
    fun d14_chain_py_testnet_start_rejected_on_mainnet(fx: &signer, publisher: &signer, user: &signer) {
        chain_py_setup(fx, publisher, 1);
        studio::start_work(user, s(CHAIN_PY_COMMISSION), CHAIN_PY_START_FEE, CHAIN_PY_EXPIRES, CHAIN_PY_START_SIG);
    }

    // ...non vale per un altro wallet (che l'ha vista passare nel mempool o in un log)...
    #[test(fx = @aptos_framework, publisher = @maison, thief = @0x456)]
    #[expected_failure(abort_code = 3, location = maison::studio)]
    fun d15_chain_py_start_rejected_for_another_wallet(fx: &signer, publisher: &signer, thief: &signer) {
        chain_py_setup(fx, publisher, 2);
        fund(@0x456, 100000000);
        studio::start_work(thief, s(CHAIN_PY_COMMISSION), CHAIN_PY_START_FEE, CHAIN_PY_EXPIRES, CHAIN_PY_START_SIG);
    }

    // ...non vale con una cifra più bassa...
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 3, location = maison::studio)]
    fun d16_chain_py_mint_rejected_with_lower_fee(fx: &signer, publisher: &signer, user: &signer) {
        chain_py_setup(fx, publisher, 2);
        studio::start_work(user, s(CHAIN_PY_COMMISSION), CHAIN_PY_START_FEE, CHAIN_PY_EXPIRES, CHAIN_PY_START_SIG);
        studio::mint(user, CANVAS, s(CHAIN_PY_ARTWORK), s(CHAIN_PY_COMMISSION), s(CHAIN_PY_NAME), s(CHAIN_PY_DESC),
            s(CHAIN_PY_URI), true, CHAIN_PY_ROYALTY, CHAIN_PY_MINT_FEE - 1, CHAIN_PY_EXPIRES, CHAIN_PY_MINT_SIG);
    }

    // ...né senza la sua commissione (per coniare senza aver pagato l'inizio lavoro)...
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 3, location = maison::studio)]
    fun d17_chain_py_mint_rejected_without_its_commission(fx: &signer, publisher: &signer, user: &signer) {
        chain_py_setup(fx, publisher, 2);
        studio::mint(user, CANVAS, s(CHAIN_PY_ARTWORK), s(b""), s(CHAIN_PY_NAME), s(CHAIN_PY_DESC),
            s(CHAIN_PY_URI), true, CHAIN_PY_ROYALTY, CHAIN_PY_MINT_FEE, CHAIN_PY_EXPIRES, CHAIN_PY_MINT_SIG);
    }

    // ...e dopo 5 minuti e un secondo è scaduta.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 2, location = maison::studio)]
    fun d18_chain_py_signature_expires_after_five_minutes(fx: &signer, publisher: &signer, user: &signer) {
        chain_py_setup(fx, publisher, 2);
        timestamp::update_global_time_for_test_secs(CHAIN_PY_EXPIRES + 1);
        studio::start_work(user, s(CHAIN_PY_COMMISSION), CHAIN_PY_START_FEE, CHAIN_PY_EXPIRES, CHAIN_PY_START_SIG);
    }

    // Una firma di conio per la versione "non modificabile" non conia un'opera modificabile (e viceversa):
    // il sì/no è nei byte firmati. Qui la firma Founder di chain.py (editable = false) usata con true.
    #[test(fx = @aptos_framework, publisher = @maison, user = @0x123)]
    #[expected_failure(abort_code = 3, location = maison::studio)]
    fun d19_chain_py_mint_signature_bound_to_editable_flag(fx: &signer, publisher: &signer, user: &signer) {
        chain_py_setup(fx, publisher, 2);
        studio::mint(user, CANVAS, s(b"Founder_0001"), s(b""), s(b"Founder #1"), s(b""), s(CHAIN_PY_FOUNDER_URI),
            true, 0, 0, CHAIN_PY_EXPIRES, CHAIN_PY_FOUNDER_SIG);
    }
}
