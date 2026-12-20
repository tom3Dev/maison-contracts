/// Maison.apt, mercato: la Casa. Regole comuni a scambio, asta e asta in diretta.
///
/// - Amministrazione: commissione della Casa (in punti base, mai oltre il 5%), indirizzo che la
///   incassa, pausa, passaggio di consegne in due tempi (come in maison::studio).
/// - Deposito: ogni inserzione o asta ha un SUO oggetto che custodisce il token (e, per le aste,
///   gli APT della puntata). Un guaio in un deposito non tocca gli altri. L'oggetto non ha un
///   proprietario umano (vedi NOBODY): solo questo pacchetto può muovere ciò che contiene.
/// - Pagamento: royalty letta dal token (aptos_token_objects), commissione, resto al venditore.
/// - Solo opere Maison.apt: il deposito accetta un token solo se maison::studio lo riconosce
///   (studio::is_artwork). Nessun altro token entra nel mercato.
///
/// L'amministratore NON ha nessuna strada verso token o APT in deposito, e non può influire su
/// un'asta già aperta. Può solo: cambiare la commissione (vale per le inserzioni e le aste
/// FUTURE, e chi vende mette un tetto con `max_fee_bps`), scegliere l'indirizzo che la incassa,
/// e mettere in pausa. La pausa ferma solo le cose NUOVE (inserzioni, aste, offerte, acquisti a
/// prezzo fisso, accettare un'offerta, cambi di prezzo). Non ferma mai le uscite (annullare,
/// chiudere un'asta finita, rimborsi) né le aste già aperte, che continuano con le loro regole:
/// puntate e "compra subito" restano possibili, così la pausa non può decidere chi vince.
/// Pubblicato immutabile.
module maison_market::house {
    use std::option::{Self, Option};
    use std::signer;
    use aptos_framework::aptos_account;
    use aptos_framework::event;
    use aptos_framework::object::{Self, DeleteRef, ExtendRef, Object};
    use aptos_token_objects::royalty;
    use aptos_token_objects::token::{Self, Token};
    use maison::studio;

    friend maison_market::exchange;
    friend maison_market::auction;

    /// Solo l'amministratore.
    const E_NOT_ADMIN: u64 = 1;
    /// Nessun passaggio di amministrazione in corso per questo indirizzo.
    const E_NOT_PENDING: u64 = 2;
    /// Commissione oltre il 5%.
    const E_FEE_TOO_HIGH: u64 = 3;
    /// Indirizzo riservato: non può incassare.
    const E_BAD_ADDRESS: u64 = 4;
    /// Mercato in pausa: niente azioni nuove (le uscite restano aperte).
    const E_PAUSED: u64 = 5;
    /// Solo il proprietario diretto del token.
    const E_NOT_OWNER: u64 = 6;
    /// Deposito inesistente.
    const E_NO_ESCROW: u64 = 7;
    /// Non è un'opera di Maison.apt.
    const E_NOT_MAISON: u64 = 8;
    /// Opera "nascosta" dal proprietario (object::burn del framework): prima va fatta riapparire.
    const E_HIDDEN: u64 = 9;
    /// La commissione della Casa di adesso supera il massimo accettato da chi vende.
    const E_FEE_ABOVE_MAX: u64 = 10;

    const MAX_FEE_BPS: u64 = 500;    // 5%
    const INITIAL_FEE_BPS: u64 = 100;    // 1%: commissione della Casa alla pubblicazione
    // Proprietario degli oggetti-deposito: l'indirizzo zero, per cui nessuno può firmare.
    // NON il venditore (come fa invece l'esempio di aptos-core): il framework lascia prelevare
    // da un deposito di APT a chiunque "possieda" l'oggetto anche indirettamente
    // (object::owns risale la catena dei proprietari), quindi un venditore proprietario del
    // deposito potrebbe prendersi le puntate. Con nessuno in cima alla catena, nessuno può.
    const NOBODY: address = @0x0;
    const BPS: u64 = 10000;

    struct House has key {
        admin: address,
        pending_admin: Option<address>,
        fee_bps: u64,                  // commissione per le inserzioni create da ora in poi
        fee_address: address,          // chi incassa la commissione
        paused: bool,
    }

    // Dentro l'oggetto-deposito (schema di aptos-core/move-examples/marketplace: un oggetto per
    // inserzione, trasferimento spento, ExtendRef e DeleteRef dentro). Il proprietario è NOBODY
    // e il trasferimento è spento: nessuno può spostare l'oggetto o ciò che contiene. Solo
    // questo pacchetto, con `extend`, muove il token e gli APT.
    #[resource_group_member(group = aptos_framework::object::ObjectGroup)]
    struct Escrow has key {
        token: Object<Token>,
        seller: address,
        extend: ExtendRef,
        delete: DeleteRef,
    }

    #[event]
    struct FeeChanged has drop, store { fee_bps: u64 }

    #[event]
    struct FeeAddressChanged has drop, store { fee_address: address }

    #[event]
    struct PausedChanged has drop, store { paused: bool }

    #[event]
    struct AdminOffered has drop, store { admin: address, new_admin: address }

    #[event]
    struct AdminChanged has drop, store { old_admin: address, new_admin: address }

    fun init_module(publisher: &signer) {
        let admin = signer::address_of(publisher);
        move_to(publisher, House {
            admin, pending_admin: option::none(), fee_bps: INITIAL_FEE_BPS, fee_address: admin, paused: false,
        });
    }

    // ---------- amministrazione ----------

    fun check_admin(admin: &signer) acquires House {
        assert!(signer::address_of(admin) == borrow_global<House>(@maison_market).admin, E_NOT_ADMIN);
    }

    /// Commissione della Casa per le inserzioni e le aste create da ora in poi (quelle già aperte
    /// tengono la commissione che avevano alla nascita). Mai oltre il 5%.
    public entry fun set_fee(admin: &signer, fee_bps: u64) acquires House {
        check_admin(admin);
        assert!(fee_bps <= MAX_FEE_BPS, E_FEE_TOO_HIGH);
        borrow_global_mut<House>(@maison_market).fee_bps = fee_bps;
        event::emit(FeeChanged { fee_bps });
    }

    /// Chi incassa la commissione. Gli indirizzi riservati del sistema sono rifiutati: un
    /// indirizzo che non può ricevere APT bloccherebbe ogni vendita.
    public entry fun set_fee_address(admin: &signer, fee_address: address) acquires House {
        check_admin(admin);
        assert!(payable(fee_address), E_BAD_ADDRESS);
        borrow_global_mut<House>(@maison_market).fee_address = fee_address;
        event::emit(FeeAddressChanged { fee_address });
    }

    /// Pausa: ferma le cose NUOVE (inserzioni, aste, offerte, acquisti a prezzo fisso, accettare
    /// un'offerta, cambi di prezzo). Non ferma mai le uscite (annullare, chiudere un'asta finita,
    /// rimborsi) né le aste già aperte: lì si continua a puntare e a comprare subito.
    public entry fun set_paused(admin: &signer, paused: bool) acquires House {
        check_admin(admin);
        borrow_global_mut<House>(@maison_market).paused = paused;
        event::emit(PausedChanged { paused });
    }

    /// Passaggio dell'amministrazione in due tempi: un indirizzo sbagliato non blocca nulla.
    /// Chi accetta ha firmato, quindi è un account vero che può incassare la commissione.
    public entry fun offer_admin(admin: &signer, new_admin: address) acquires House {
        check_admin(admin);
        borrow_global_mut<House>(@maison_market).pending_admin = option::some(new_admin);
        event::emit(AdminOffered { admin: signer::address_of(admin), new_admin });
    }

    public entry fun accept_admin(new_admin: &signer) acquires House {
        let house = borrow_global_mut<House>(@maison_market);
        let who = signer::address_of(new_admin);
        assert!(house.pending_admin == option::some(who), E_NOT_PENDING);
        // La commissione segue l'amministrazione SOLO se la incassava il vecchio amministratore:
        // così dopo un passaggio di consegne non continua ad andare a un wallet dismesso.
        // Se invece era stato scelto un indirizzo a parte (una cassa), resta quello.
        let old_admin = house.admin;
        if (house.fee_address == old_admin) {
            house.fee_address = who;
            event::emit(FeeAddressChanged { fee_address: who });
        };
        house.admin = who;
        house.pending_admin = option::none();
        event::emit(AdminChanged { old_admin, new_admin: who });
    }

    // ---------- conti: royalty + commissione, mai oltre il prezzo ----------

    // amount * num / den in u128 (nessun overflow), mai più di amount; den 0 = niente.
    fun portion(amount: u64, num: u64, den: u64): u64 {
        if (den == 0) return 0;
        let p = (amount as u128) * (num as u128) / (den as u128);
        if (p > (amount as u128)) amount else (p as u64)
    }

    /// Divide un prezzo in (royalty, commissione, venditore). Le tre parti sommano SEMPRE al
    /// prezzo: la royalty ha la precedenza, la commissione si prende al più quel che resta, gli
    /// arrotondamenti (per difetto) vanno al venditore.
    public fun split(price: u64, roy_num: u64, roy_den: u64, fee_bps: u64): (u64, u64, u64) {
        let royalty = portion(price, roy_num, roy_den);
        let fee = portion(price, fee_bps, BPS);
        if (fee > price - royalty) fee = price - royalty;
        (royalty, fee, price - royalty - fee)
    }

    // Gli indirizzi riservati (0x0, 0x1, 0x3) non possono diventare account: su una rete senza
    // "account di default" un pagamento verso di loro fallirebbe e bloccherebbe ogni vendita.
    fun payable(addr: address): bool { addr != @0x0 && addr != @0x1 && addr != @0x3 }

    /// Royalty del token adesso: (beneficiario, numeratore, denominatore). (0x0, 0, 1) = nessuna.
    /// token::royalty legge prima il token e, se non ne ha, la collezione.
    public fun royalty_of(token: Object<Token>): (address, u64, u64) {
        let r = token::royalty(token);
        if (option::is_some(&r)) {
            let r = option::destroy_some(r);
            (royalty::payee_address(&r), royalty::numerator(&r), royalty::denominator(&r))
        } else (@0x0, 0, 1)
    }

    /// Paga una vendita da `from` (il compratore, o il deposito che custodisce la puntata).
    /// La royalty si legge dal token al momento del pagamento e va al suo beneficiario: per le
    /// opere Maison.apt è il "cassetto" dell'opera (un oggetto di maison::studio) e non cambia mai.
    /// `fee_bps` è la commissione della Casa annotata alla nascita dell'inserzione.
    /// Rende (beneficiario della royalty, royalty, commissione).
    public(friend) fun pay(
        from: &signer, token: Object<Token>, seller: address, price: u64, fee_bps: u64,
    ): (address, u64, u64) acquires House {
        let (payee, num, den) = royalty_of(token);
        let (royalty, fee, rest) = split(price, num, den, fee_bps);
        // aptos_account::transfer crea, se manca, il deposito APT di chi riceve: funziona anche
        // verso l'indirizzo di un oggetto (il cassetto delle royalty) e nessuno può rifiutarlo.
        if (royalty > 0) aptos_account::transfer(from, payee, royalty);
        if (fee > 0) aptos_account::transfer(from, borrow_global<House>(@maison_market).fee_address, fee);
        if (rest > 0) aptos_account::transfer(from, seller, rest);
        (payee, royalty, fee)
    }

    // ---------- deposito del token ----------

    /// L'indirizzo proprietario di tutti gli oggetti-deposito: nessuno.
    public fun nobody(): address { NOBODY }

    /// Solo le opere coniate da maison::studio, e non "nascoste": il framework lascia al
    /// proprietario un object::burn reversibile che fa sparire l'oggetto dagli indexer; un'opera
    /// venduta così arriverebbe nascosta a chi compra.
    public fun assert_artwork(token: Object<Token>) {
        assert!(studio::is_artwork(object::object_address(&token)), E_NOT_MAISON);
        assert!(!object::is_burnt(token), E_HIDDEN);
    }

    public(friend) fun assert_not_paused() acquires House {
        assert!(!borrow_global<House>(@maison_market).paused, E_PAUSED);
    }

    /// La commissione della Casa di adesso, se non supera `max_fee_bps` (il massimo che chi
    /// vende ha visto e accettato: lo protegge se viene alzata un attimo prima).
    public(friend) fun fee_within(max_fee_bps: u64): u64 acquires House {
        let fee_bps = borrow_global<House>(@maison_market).fee_bps;
        assert!(fee_bps <= max_fee_bps, E_FEE_ABOVE_MAX);
        fee_bps
    }

    /// Apre un deposito e ci sposta il token. Solo il proprietario DIRETTO può farlo.
    /// Rende il firmatario del deposito (per aggiungervi i dati dell'inserzione o dell'asta) e
    /// la commissione della Casa da annotare.
    public(friend) fun open_escrow(seller: &signer, token: Object<Token>, max_fee_bps: u64): (signer, u64) acquires House {
        assert_not_paused();
        let fee_bps = fee_within(max_fee_bps);
        let seller_addr = signer::address_of(seller);
        assert_artwork(token);
        assert!(object::is_owner(token, seller_addr), E_NOT_OWNER);
        let cref = object::create_object(NOBODY);
        object::disable_ungated_transfer(&object::generate_transfer_ref(&cref));
        let escrow = object::generate_signer(&cref);
        move_to(&escrow, Escrow {
            token, seller: seller_addr,
            extend: object::generate_extend_ref(&cref),
            delete: object::generate_delete_ref(&cref),
        });
        object::transfer(seller, token, signer::address_of(&escrow));
        (escrow, fee_bps)
    }

    /// Firmatario del deposito: serve ai moduli del mercato per pagare o rimborsare la puntata.
    public(friend) fun escrow_signer(escrow: address): signer acquires Escrow {
        assert!(exists<Escrow>(escrow), E_NO_ESCROW);
        object::generate_signer_for_extending(&borrow_global<Escrow>(escrow).extend)
    }

    /// Chiude il deposito: consegna il token a `to` e cancella l'oggetto. Il token c'è di sicuro:
    /// un'opera Maison.apt in deposito non può uscire né sparire per altre vie (nessuno ha
    /// strumenti per spostarla, e studio::burn chiede il proprietario diretto, che è il deposito).
    public(friend) fun close(escrow: address, to: address) acquires Escrow {
        let Escrow { token, seller: _, extend, delete } = move_from<Escrow>(escrow);
        object::transfer(&object::generate_signer_for_extending(&extend), token, to);
        object::delete(delete);
    }

    /// Cancella il deposito SENZA consegnare nulla. Solo per auction::settle, nel caso (oggi
    /// irraggiungibile) in cui l'opera non sia più consegnabile: vedi `deliverable`.
    public(friend) fun discard(escrow: address) acquires Escrow {
        let Escrow { token: _, seller: _, extend: _, delete } = move_from<Escrow>(escrow);
        object::delete(delete);
    }

    // ---------- letture ----------

    #[view]
    public fun admin(): address acquires House { borrow_global<House>(@maison_market).admin }

    #[view]
    /// Chi è stato proposto come nuovo amministratore e non ha ancora accettato (none = nessuno).
    public fun pending_admin(): Option<address> acquires House { borrow_global<House>(@maison_market).pending_admin }

    #[view]
    /// L'opera è nel deposito e si può consegnare? Oggi è sempre vero: è la rete di sicurezza
    /// di auction::settle, se un giorno il framework o lo studio aprissero una strada.
    public fun deliverable(escrow: address): bool acquires Escrow {
        assert!(exists<Escrow>(escrow), E_NO_ESCROW);
        let token = borrow_global<Escrow>(escrow).token;
        object::object_exists<Token>(object::object_address(&token))
            && object::owner(token) == escrow && object::ungated_transfer_allowed(token)
    }

    #[view]
    /// Commissione della Casa per le inserzioni e le aste create da ora in poi.
    public fun fee_bps(): u64 acquires House { borrow_global<House>(@maison_market).fee_bps }

    #[view]
    public fun fee_address(): address acquires House { borrow_global<House>(@maison_market).fee_address }

    #[view]
    public fun paused(): bool acquires House { borrow_global<House>(@maison_market).paused }

    #[view]
    /// (token, venditore) di un deposito.
    public fun escrow_info(escrow: address): (address, address) acquires Escrow {
        assert!(exists<Escrow>(escrow), E_NO_ESCROW);
        let e = borrow_global<Escrow>(escrow);
        (object::object_address(&e.token), e.seller)
    }

    #[view]
    /// Quanto va a chi per un prezzo, con la royalty del token e la commissione di ADESSO
    /// (per un'inserzione o un'asta già aperta vale quella annotata: exchange::listing_fee,
    /// auction::auction_fee, da passare a `split`):
    /// (beneficiario royalty, royalty, commissione, venditore).
    public fun quote(token: Object<Token>, price: u64): (address, u64, u64, u64) acquires House {
        let (payee, num, den) = royalty_of(token);
        let (royalty, fee, rest) = split(price, num, den, fee_bps());
        (payee, royalty, fee, rest)
    }

    #[test_only]
    public fun init_for_test(publisher: &signer) { init_module(publisher) }
}
