/// Maison.apt: commissioni e conio delle opere di Giotto (versione 5).
///
/// 1. start_work: l'utente paga la commissione di inizio lavoro (prima che Giotto dipinga).
/// 2. mint: paga la commissione di fine lavoro e riceve l'opera nel suo wallet.
///    Al conio si decidono, per sempre: modificabile sì/no e royalty del creatore (0-10%).
///    A questa si aggiunge sempre il 2,5% della Maison: il token ha una sola royalty (somma delle due)
///    pagata a un "cassetto" dell'opera. Le quote sono fisse; chi riceve la quota del creatore no:
///    è il "titolare del diritto di royalty" (all'inizio il creatore), vedi il punto 7.
/// 3. edit: solo il proprietario attuale di un'opera modificabile, con commissione.
/// 4. refund: se il lavoro non riesce, l'amministratore restituisce l'inizio lavoro a chi l'ha pagato.
///    Una commissione rimborsata non si può più coniare né pagare di nuovo.
/// 5. burn: SOLO il proprietario attuale elimina un'opera coniata (l'amministratore non può); dalla versione 6
///    solo se il diritto di royalty è anche suo (o la royalty del creatore è 0).
///    Un'opera eliminata non si può coniare di nuovo.
/// 6. set_paused / pause: l'amministratore può fermare e riaprire start_work, mint ed edit; un
///    "guardiano" scelto da lui può SOLO fermare (mai riaprire, mai altro). Mai rimborsi, eliminazioni,
///    royalty (ritiri e vendita del diritto), soffitta e amministrazione.
/// 7. Royalty (versione 5): ritira SOLO il titolare del diritto (withdraw_royalties), e con lui parte
///    anche la quota della Maison all'amministratore; l'amministratore può ritirare da solo la quota
///    della Maison (withdraw_maison_royalties). I conti sono cumulativi: a ciascuno spetta il totale
///    mai arrivato nel cassetto per la sua quota, meno quanto ha già preso.
///    Il diritto passa di mano SOLO con la vendita a prezzo fisso (list_right o, dalla v6, list_right_to riservata a
///    un solo indirizzo; buy_right; da 0,1 APT,
///    1% alla Maison): niente regali, così la commissione non si aggira. Prima del cambio di titolare
///    il cassetto si salda: il vecchio titolare prende tutto quello maturato fin lì, il nuovo solo le
///    royalty future. Un'opera eliminata non ha più vendita del diritto (burn toglie quella in corso);
///    i ritiri restano sempre aperti.
/// 8. send_to_attic: manda in "soffitta" (l'indirizzo di nessuno) fino a 50 oggetti propri in una
///    transazione, anche non di Maison.apt. Le opere vive di questo contratto no: per quelle c'è burn.
/// start_work, mint ed edit richiedono una firma del sito valida per quel wallet, quei dati e quella cifra.
/// La royalty non si può cambiare mai: il contratto non crea lo strumento per farlo.
/// Pubblicato immutabile: nessuno, nemmeno noi, può cambiarne il codice.
///
/// Il disegno sta sulla catena (versione 4): ogni token ha una risorsa Canvas con il disegno compresso.
/// Il primo byte dice il formato: 0x01 = SVG compresso con zlib (RFC 1950); 0x02 = pennellate compatte
/// (tavolozza di colori e 6 byte per pennellata, compresse con zlib: il formato è descritto nella pagina
/// "Contract" del sito e da maison_canvas.py). Al più 60.000 byte: una transazione Aptos ne porta 64 KB. La firma del sito
/// copre lo sha3-256 di quei byte: nessuno può coniare o modificare con un disegno diverso da quello firmato.
/// Lo spazio lo paga chi firma la transazione (conio o modifica); l'eliminazione lo libera.
module maison::studio {
    use std::bcs;
    use std::hash;
    use std::option::{Self, Option};
    use std::signer;
    use std::string::{Self, String};
    use std::vector;
    use aptos_std::ed25519;
    use aptos_std::table::{Self, Table};
    use aptos_framework::aptos_account;
    use aptos_framework::chain_id;
    use aptos_framework::event;
    use aptos_framework::fungible_asset::Metadata;
    use aptos_framework::object::{Self, ExtendRef, Object, ObjectCore};
    use aptos_framework::primary_fungible_store;
    use aptos_framework::timestamp;
    use aptos_token_objects::collection;
    use aptos_token_objects::royalty;
    use aptos_token_objects::token::{Self, Token};

    /// Solo l'amministratore.
    const E_NOT_ADMIN: u64 = 1;
    /// Autorizzazione scaduta.
    const E_EXPIRED: u64 = 2;
    /// Firma del sito non valida.
    const E_BAD_SIGNATURE: u64 = 3;
    /// Quest'opera è già stata coniata.
    const E_ALREADY_MINTED: u64 = 4;
    /// Questa commissione è già stata pagata.
    const E_ALREADY_PAID: u64 = 5;
    /// Chiave del sito non valida o non impostata.
    const E_BAD_KEY: u64 = 6;
    /// Nessun passaggio di amministrazione in corso per questo indirizzo.
    const E_NOT_PENDING: u64 = 7;
    /// Royalty oltre il 10%.
    const E_ROYALTY_TOO_HIGH: u64 = 8;
    /// Solo il proprietario attuale.
    const E_NOT_OWNER: u64 = 9;
    /// Opera non modificabile.
    const E_NOT_EDITABLE: u64 = 10;
    /// Non è un'opera di Maison.apt.
    const E_NOT_MAISON: u64 = 11;
    /// Identificativo vuoto o oltre 64 byte.
    const E_BAD_ID: u64 = 12;
    /// Questa commissione non esiste (inizio lavoro mai pagato).
    const E_NO_COMMISSION: u64 = 13;
    /// Questa commissione è stata rimborsata.
    const E_REFUNDED: u64 = 14;
    /// La commissione è stata pagata da un altro wallet.
    const E_NOT_PAYER: u64 = 15;
    /// Quest'opera è stata eliminata: non si può coniare di nuovo.
    const E_BURNED: u64 = 16;
    /// Il contratto è in pausa: niente nuovi pagamenti, coni o modifiche.
    const E_PAUSED: u64 = 17;
    /// Nel cassetto delle royalty non c'è niente da ritirare (per questa moneta).
    const E_NOTHING_TO_WITHDRAW: u64 = 18;
    /// Questa commissione ha già coniato la sua opera: un pagamento, un'opera.
    const E_COMMISSION_USED: u64 = 19;
    /// Solo l'amministratore o il guardiano.
    const E_NOT_GUARDIAN: u64 = 20;
    /// Le royalty si ritirano solo in APT.
    const E_ONLY_APT: u64 = 21;
    /// Disegno vuoto, oltre il limite o di un formato sconosciuto.
    const E_BAD_CANVAS: u64 = 22;
    /// Solo il titolare attuale del diritto di royalty.
    const E_NOT_HOLDER: u64 = 23;
    /// Il diritto di royalty di quest'opera non è in vendita.
    const E_NOT_LISTED: u64 = 24;
    /// Il prezzo in vendita non è quello atteso (è cambiato).
    const E_WRONG_PRICE: u64 = 25;
    /// Prezzo zero o oltre il tetto.
    const E_BAD_PRICE: u64 = 26;
    /// Il diritto è già di questo indirizzo.
    const E_SAME_HOLDER: u64 = 27;
    /// Soffitta: elenco vuoto o oltre 50 oggetti.
    const E_BAD_BATCH: u64 = 28;
    /// Soffitta: l'oggetto non si può trasferire liberamente.
    const E_NOT_TRANSFERABLE: u64 = 29;
    /// Soffitta: le opere vive di Maison.apt si eliminano con burn.
    const E_IS_ARTWORK: u64 = 30;
    /// Soffitta: a quell'indirizzo non c'è un oggetto.
    const E_NOT_OBJECT: u64 = 31;
    // 32 non si usa più (era E_BAD_RECIPIENT del regalo del diritto, tolto prima della pubblicazione).
    /// Opera eliminata: il suo diritto di royalty non si mette più in vendita né si compra.
    const E_ARTWORK_BURNED: u64 = 33;
    /// Il diritto di royalty di quest'opera è di un'altra persona: chi possiede l'opera non può eliminarla.
    const E_RIGHT_ELSEWHERE: u64 = 34;
    /// Vendita riservata: l'indirizzo scelto non è valido (0x0, la soffitta, il cassetto o il titolare stesso).
    const E_BAD_BUYER: u64 = 35;
    /// Il diritto è in vendita riservata a un altro indirizzo.
    const E_RESERVED: u64 = 36;

    // Domini nuovi rispetto al contratto di testnet (START_V1, MINT_V2, EDIT_V1):
    // una firma fatta per la versione 1 non vale mai per la versione 2.
    const START_DOMAIN: vector<u8> = b"MAISON_START_V2";
    const MINT_DOMAIN: vector<u8> = b"MAISON_MINT_V4";
    const EDIT_DOMAIN: vector<u8> = b"MAISON_EDIT_V3";
    const COLLECTION_NAME: vector<u8> = b"Maison.apt";
    const COLLECTION_DESCRIPTION: vector<u8> = b"Artworks painted by Giotto, the resident AI artist of Maison.apt.";
    const COLLECTION_URI: vector<u8> = b"https://maisonapt.app";
    const HOUSE_SEED: vector<u8> = b"maison-house";
    const DRAWER_SEED: vector<u8> = b"maison-drawer:";
    // Proprietario dei cassetti: l'indirizzo "di nessuno" di Aptos (quello degli oggetti bruciati).
    const NOBODY: address = @0xffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff;
    const MAX_ROYALTY_BPS: u64 = 1000;    // 10%: tetto della parte del creatore
    const MAISON_ROYALTY_BPS: u64 = 250;  // 2,5%: parte fissa della Maison, su ogni opera
    const BPS: u64 = 10000;
    const MAX_CANVAS_BYTES: u64 = 60000;  // disegno compresso: con i campi più lunghi la transazione resta sotto 64 KB
    const FORMAT_SVG: u8 = 1;             // 0x01 = zlib(SVG)
    const FORMAT_STROKES: u8 = 2;         // 0x02 = pennellate compatte (zlib)
    const MAX_ID_BYTES: u64 = 64;         // come mint.py (MAX_ID_BYTES)
    const RIGHT_FEE_BPS: u64 = 100;       // 1%: commissione della Maison sulla vendita del diritto
    const MIN_RIGHT_PRICE: u64 = 10000000;          // 0,1 APT in octas: prezzo minimo del diritto
    const MAX_RIGHT_PRICE: u64 = 1000000000000000;  // 10 milioni di APT in octas: tetto di buon senso
    const MAX_ATTIC: u64 = 50;            // oggetti per transazione in soffitta

    // Stato di una commissione: pagata -> coniata, oppure pagata -> rimborsata. Mai indietro.
    const STATE_PAID: u8 = 0;
    const STATE_MINTED: u8 = 1;
    const STATE_REFUNDED: u8 = 2;

    struct Commission has copy, drop, store {
        payer: address,                    // chi ha pagato l'inizio lavoro (e chi riceve il rimborso)
        fee: u64,                          // quanto ha pagato, in octas (la cifra del rimborso)
        state: u8,
    }

    struct House has key {
        admin: address,                    // riceve le commissioni, rimborsa, cambia la chiave del sito
        pending_admin: Option<address>,
        signer_key: vector<u8>,            // chiave pubblica ed25519 del sito
        creator: ExtendRef,                // oggetto che possiede la collezione
        started: Table<String, Commission>,  // commissione -> chi l'ha pagata, quanto, stato
        minted: Table<String, address>,    // opera -> token (solo opere vive)
        burned: Table<String, address>,    // opera eliminata -> token che era (mai più coniabile)
        paused: bool,                      // true = fermi start_work, mint, edit (e nient'altro)
        guardian: Option<address>,         // può solo mettere in pausa; lo sceglie e lo toglie l'amministratore
    }

    // Il cassetto delle royalty di UN'opera: un oggetto a sé, con indirizzo ricavato dall'id dell'opera.
    // È il beneficiario (payee) della royalty del token. Resta anche dopo l'eliminazione del token,
    // così quello che c'è dentro si può sempre ritirare. Le due quote sono fisse dal conio.
    // Conti cumulativi: totale arrivato = saldo + preso dalla Maison + preso dai titolari.
    #[resource_group_member(group = aptos_framework::object::ObjectGroup)]
    struct Drawer has key {
        extend: ExtendRef,                 // per far uscire i fondi: lo usa solo settle
        artwork_id: String,
        creator: address,                  // primo creatore (solo informazione)
        holder: address,                   // titolare del diritto: riceve la quota del creatore
        maison_bps: u64,
        creator_bps: u64,
        taken_maison: u128,                // octas già usciti verso la Maison
        taken_holder: u128,                // octas già usciti verso i titolari (tutti, anche i precedenti)
        listing: Option<u64>,              // prezzo in vendita del diritto (none = non in vendita)
        reserved: Option<address>,         // v6: vendita riservata a questo indirizzo (none = per chiunque)
    }

    // Dentro ogni token: chi l'ha commissionata, lo strumento per eliminarla e,
    // se modificabile, quello per modificarla.
    #[resource_group_member(group = aptos_framework::object::ObjectGroup)]
    struct Artwork has key {
        artwork_id: String,
        commissioner: address,
        edits: u64,                        // numero di modifiche: rende ogni firma di modifica usa-e-getta
        mutator: Option<token::MutatorRef>,  // none = non modificabile, per sempre
        burner: token::BurnRef,
    }

    // Il disegno dell'opera, nel token ma fuori dal gruppo delle risorse dell'oggetto: un
    // trasferimento non deve leggere (e pagare) qualche KB di disegno.
    struct Canvas has key {
        data: vector<u8>,                  // 0x01 + zlib(SVG)
    }

    #[event]
    /// Un disegno scritto sulla catena: al conio (edit = 0) o a una modifica (edit = numero della modifica + 1).
    struct Painted has drop, store { token: address, hash: vector<u8>, edit: u64 }

    #[event]
    struct WorkStarted has drop, store { commission_id: String, payer: address, fee: u64 }

    #[event]
    struct Refunded has drop, store { commission_id: String, payer: address, fee: u64, admin: address }

    #[event]
    struct Minted has drop, store {
        token: address, artwork_id: String, commission_id: String, owner: address, editable: bool,
        royalty_bps: u64,                  // parte del creatore
        maison_bps: u64,                   // parte della Maison
        drawer: address,                   // cassetto delle royalty (payee del token)
        fee: u64,
    }

    #[event]
    struct Edited has drop, store { token: address, owner: address, edit: u64, fee: u64 }

    #[event]
    /// owner = il proprietario che ha eliminato l'opera (solo lui può).
    struct Burned has drop, store { token: address, artwork_id: String, owner: address }

    #[event]
    /// Royalty uscite dal cassetto di un'opera (sempre APT): to_maison all'amministratore di allora,
    /// to_holder al titolare del diritto. by = chi ha firmato (titolare, amministratore, compratore).
    struct RoyaltyWithdrawn has drop, store {
        artwork_id: String, drawer: address, asset: address, admin: address, to_maison: u64,
        holder: address, to_holder: u64, by: address,
    }

    #[event]
    /// Diritto di royalty messo in vendita (o prezzo cambiato).
    struct RightListed has drop, store { artwork_id: String, holder: address, price: u64 }

    #[event]
    /// v6: la vendita appena messa è riservata a `buyer` (esce insieme a RightListed).
    struct RightReserved has drop, store { artwork_id: String, holder: address, price: u64, buyer: address }

    #[event]
    /// Vendita tolta: dal titolare, oppure da sola alla vendita del diritto o all'eliminazione dell'opera.
    struct RightUnlisted has drop, store { artwork_id: String, holder: address }

    #[event]
    /// Diritto venduto: price = fee (alla Maison) + to_seller.
    struct RightSold has drop, store {
        artwork_id: String, seller: address, buyer: address, price: u64, fee: u64, admin: address, to_seller: u64,
    }

    #[event]
    /// Oggetti mandati in soffitta (all'indirizzo di nessuno), in quest'ordine.
    struct SentToAttic has drop, store { owner: address, objects: vector<address> }

    #[event]
    /// by = chi ha cambiato la pausa (l'amministratore, oppure il guardiano quando la mette).
    struct PausedChanged has drop, store { by: address, paused: bool }

    #[event]
    /// guardian = il nuovo guardiano (none = tolto).
    struct GuardianChanged has drop, store { admin: address, guardian: Option<address> }

    #[event]
    struct SignerKeyChanged has drop, store { admin: address, key: vector<u8> }

    #[event]
    struct AdminOffered has drop, store { admin: address, new_admin: address }

    #[event]
    struct AdminChanged has drop, store { old_admin: address, new_admin: address }

    fun init_module(publisher: &signer) {
        let house = object::create_named_object(publisher, HOUSE_SEED);
        let creator = object::generate_signer(&house);
        let coll = collection::create_unlimited_collection(
            &creator,
            string::utf8(COLLECTION_DESCRIPTION),
            string::utf8(COLLECTION_NAME),
            option::none(),
            string::utf8(COLLECTION_URI),
        );
        // Casa e collezione non si possono trasferire: nessuno, nemmeno chi pubblica,
        // può prendersi la collezione e coniare fuori da questo contratto.
        object::disable_ungated_transfer(&object::generate_transfer_ref(&house));
        object::disable_ungated_transfer(&object::generate_transfer_ref(&coll));
        move_to(publisher, House {
            admin: signer::address_of(publisher),
            pending_admin: option::none(),
            signer_key: vector::empty(),
            creator: object::generate_extend_ref(&house),
            started: table::new(),
            minted: table::new(),
            burned: table::new(),
            paused: false,
            guardian: option::none(),
        });
    }

    // ---------- firme del sito (stessi byte in mint.py) ----------

    fun header(domain: vector<u8>, chain: u8, who: address): vector<u8> {
        let msg = domain;
        vector::append(&mut msg, bcs::to_bytes(&chain));
        vector::append(&mut msg, bcs::to_bytes(&@maison));
        vector::append(&mut msg, bcs::to_bytes(&who));
        msg
    }

    public fun start_message(chain: u8, payer: address, commission_id: String, fee: u64, expires: u64): vector<u8> {
        let msg = header(START_DOMAIN, chain, payer);
        vector::append(&mut msg, bcs::to_bytes(&commission_id));
        vector::append(&mut msg, bcs::to_bytes(&fee));
        vector::append(&mut msg, bcs::to_bytes(&expires));
        msg
    }

    /// commission_id vuoto = opera senza commissione pagata sulla catena (per esempio Founder).
    /// canvas_hash = sha3-256 del disegno (0x01 + zlib(SVG)); va in fondo al messaggio.
    public fun mint_message(
        canvas_hash: vector<u8>, chain: u8, owner: address, artwork_id: String, commission_id: String, name: String,
        description: String, uri: String, editable: bool, royalty_bps: u64, fee: u64, expires: u64,
    ): vector<u8> {
        let msg = header(MINT_DOMAIN, chain, owner);
        vector::append(&mut msg, bcs::to_bytes(&artwork_id));
        vector::append(&mut msg, bcs::to_bytes(&commission_id));
        vector::append(&mut msg, bcs::to_bytes(&name));
        vector::append(&mut msg, bcs::to_bytes(&description));
        vector::append(&mut msg, bcs::to_bytes(&uri));
        vector::append(&mut msg, bcs::to_bytes(&editable));
        vector::append(&mut msg, bcs::to_bytes(&royalty_bps));
        vector::append(&mut msg, bcs::to_bytes(&fee));
        vector::append(&mut msg, bcs::to_bytes(&expires));
        vector::append(&mut msg, bcs::to_bytes(&canvas_hash));
        msg
    }

    /// canvas_hash = sha3-256 del disegno nuovo; disegno vuoto (resta quello di prima) = sha3-256 di nulla.
    public fun edit_message(
        canvas_hash: vector<u8>, chain: u8, owner: address, token_addr: address, edit: u64, name: String, description: String,
        uri: String, fee: u64, expires: u64,
    ): vector<u8> {
        let msg = header(EDIT_DOMAIN, chain, owner);
        vector::append(&mut msg, bcs::to_bytes(&token_addr));
        vector::append(&mut msg, bcs::to_bytes(&edit));
        vector::append(&mut msg, bcs::to_bytes(&name));
        vector::append(&mut msg, bcs::to_bytes(&description));
        vector::append(&mut msg, bcs::to_bytes(&uri));
        vector::append(&mut msg, bcs::to_bytes(&fee));
        vector::append(&mut msg, bcs::to_bytes(&expires));
        vector::append(&mut msg, bcs::to_bytes(&canvas_hash));
        msg
    }

    // Controlla scadenza e firma, poi incassa la commissione.
    fun authorize(user: &signer, msg: vector<u8>, signature: vector<u8>, fee: u64, expires: u64) acquires House {
        let house = borrow_global<House>(@maison);
        assert!(!house.paused, E_PAUSED);  // la pausa ferma solo ciò che passa da qui: start_work, mint, edit
        assert!(timestamp::now_seconds() <= expires, E_EXPIRED);
        assert!(!vector::is_empty(&house.signer_key), E_BAD_KEY);
        assert!(ed25519::signature_verify_strict(
            &ed25519::new_signature_from_bytes(signature),
            &ed25519::new_unvalidated_public_key_from_bytes(house.signer_key),
            msg,
        ), E_BAD_SIGNATURE);
        if (fee > 0) aptos_account::transfer(user, house.admin, fee);
    }

    // Un disegno da scrivere: non vuoto, entro il limite, del formato noto.
    fun check_canvas(canvas: &vector<u8>) {
        let n = vector::length(canvas);
        assert!(n > 1 && n <= MAX_CANVAS_BYTES, E_BAD_CANVAS);
        let f = *vector::borrow(canvas, 0);
        assert!(f == FORMAT_SVG || f == FORMAT_STROKES, E_BAD_CANVAS);
    }

    fun check_id(id: &String) {
        let n = string::length(id);
        assert!(n > 0 && n <= MAX_ID_BYTES, E_BAD_ID);
    }

    // ---------- 1. inizio lavoro ----------

    public entry fun start_work(
        user: &signer, commission_id: String, fee: u64, expires: u64, signature: vector<u8>,
    ) acquires House {
        let payer = signer::address_of(user);
        check_id(&commission_id);
        // Anche una commissione rimborsata resta nella tabella: lo stesso id non si paga due volte.
        assert!(!table::contains(&borrow_global<House>(@maison).started, commission_id), E_ALREADY_PAID);
        authorize(user, start_message(chain_id::get(), payer, commission_id, fee, expires), signature, fee, expires);
        table::add(&mut borrow_global_mut<House>(@maison).started, commission_id,
                   Commission { payer, fee, state: STATE_PAID });
        event::emit(WorkStarted { commission_id, payer, fee });
    }

    // ---------- 1b. rimborso (il lavoro non è riuscito) ----------

    /// L'amministratore restituisce, di tasca sua, l'inizio lavoro a chi l'ha pagato: esattamente la
    /// cifra registrata, esattamente a quel wallet, una volta sola. Il contratto non custodisce fondi.
    /// Solo commissioni non ancora coniate; dopo il rimborso la commissione non si può più coniare.
    public entry fun refund(admin: &signer, commission_id: String) acquires House {
        check_admin(admin);
        let house = borrow_global_mut<House>(@maison);
        assert!(table::contains(&house.started, commission_id), E_NO_COMMISSION);
        let c = table::borrow_mut(&mut house.started, commission_id);
        assert!(c.state != STATE_REFUNDED, E_REFUNDED);
        assert!(c.state == STATE_PAID, E_ALREADY_MINTED);
        c.state = STATE_REFUNDED;          // prima lo stato, poi il denaro
        let (payer, fee) = (c.payer, c.fee);
        if (fee > 0) aptos_account::transfer(admin, payer, fee);
        event::emit(Refunded { commission_id, payer, fee, admin: signer::address_of(admin) });
    }

    // ---------- 2. conio ----------

    // L'opera non è già coniata né eliminata; la commissione (se c'è) è di questo wallet e non rimborsata.
    fun check_mintable(owner: address, artwork_id: &String, commission_id: &String) acquires House {
        check_id(artwork_id);
        let house = borrow_global<House>(@maison);
        assert!(!table::contains(&house.minted, *artwork_id), E_ALREADY_MINTED);
        assert!(!table::contains(&house.burned, *artwork_id), E_BURNED);
        if (!string::is_empty(commission_id)) {
            assert!(table::contains(&house.started, *commission_id), E_NO_COMMISSION);
            let c = table::borrow(&house.started, *commission_id);
            assert!(c.state != STATE_REFUNDED, E_REFUNDED);
            assert!(c.payer == owner, E_NOT_PAYER);
            // un pagamento, un'opera: una commissione che ha già coniato non conia di nuovo
            // (nemmeno se la sua opera è stata eliminata)
            assert!(c.state == STATE_PAID, E_COMMISSION_USED);
        }
    }

    /// commission_id: la commissione d'inizio lavoro di quest'opera; vuoto = nessuna (opere Founder).
    /// canvas: il disegno (0x01 o 0x02, vedi in cima), scritto nel token; la firma ne copre lo sha3-256.
    public entry fun mint(
        user: &signer, canvas: vector<u8>, artwork_id: String, commission_id: String, name: String, description: String,
        uri: String, editable: bool, royalty_bps: u64, fee: u64, expires: u64, signature: vector<u8>,
    ) acquires House {
        let owner = signer::address_of(user);
        assert!(royalty_bps <= MAX_ROYALTY_BPS, E_ROYALTY_TOO_HIGH);
        check_mintable(owner, &artwork_id, &commission_id);
        check_canvas(&canvas);
        let canvas_hash = hash::sha3_256(canvas);
        authorize(user, mint_message(canvas_hash, chain_id::get(), owner, artwork_id, commission_id, name, description, uri,
                                     editable, royalty_bps, fee, expires), signature, fee, expires);

        let house = borrow_global_mut<House>(@maison);
        // Da qui la commissione non è più rimborsabile.
        if (!string::is_empty(&commission_id))
            table::borrow_mut(&mut house.started, commission_id).state = STATE_MINTED;
        let creator = object::generate_signer_for_extending(&house.creator);
        // Cassetto delle royalty di quest'opera: nessuno lo può spostare, solo withdraw_royalties lo apre.
        // Il cassetto non deve appartenere a NESSUNO: su Aptos chi possiede un oggetto (anche
        // indirettamente: chi pubblica possiede la casa, la casa possiederebbe il cassetto) può
        // prelevare dai suoi fondi. Per questo passa subito all'indirizzo di nessuno.
        let dref = object::create_named_object(&creator, drawer_seed(&artwork_id));
        let drawer = object::address_from_constructor_ref(&dref);
        let tref = object::generate_transfer_ref(&dref);
        object::transfer_with_ref(object::generate_linear_transfer_ref(&tref), NOBODY);
        object::disable_ungated_transfer(&tref);
        move_to(&object::generate_signer(&dref), Drawer {
            extend: object::generate_extend_ref(&dref), artwork_id, creator: owner, holder: owner,
            maison_bps: MAISON_ROYALTY_BPS, creator_bps: royalty_bps,
            taken_maison: 0, taken_holder: 0, listing: option::none(), reserved: option::none(),
        });
        // Royalty fissata qui per sempre: Maison + creatore, pagata al cassetto.
        let r = option::some(royalty::create(MAISON_ROYALTY_BPS + royalty_bps, BPS, drawer));
        let cref = token::create(&creator, string::utf8(COLLECTION_NAME), description, name, r, uri);
        let token_addr = object::address_from_constructor_ref(&cref);
        let mutator = if (editable) option::some(token::generate_mutator_ref(&cref)) else option::none();
        let burner = token::generate_burn_ref(&cref);
        let token_signer = object::generate_signer(&cref);
        move_to(&token_signer, Artwork { artwork_id, commissioner: owner, edits: 0, mutator, burner });
        move_to(&token_signer, Canvas { data: canvas });
        event::emit(Painted { token: token_addr, hash: canvas_hash, edit: 0 });
        object::transfer(&creator, object::object_from_constructor_ref<Token>(&cref), owner);
        table::add(&mut house.minted, artwork_id, token_addr);
        event::emit(Minted {
            token: token_addr, artwork_id, commission_id, owner, editable, royalty_bps,
            maison_bps: MAISON_ROYALTY_BPS, drawer, fee,
        });
    }

    // ---------- 3. modifica (solo opere modificabili, solo il proprietario attuale) ----------

    /// canvas: il disegno nuovo; vuoto = resta quello di prima (per esempio cambia solo il titolo).
    public entry fun edit(
        user: &signer, canvas: vector<u8>, token_addr: address, name: String, description: String, uri: String,
        fee: u64, expires: u64, signature: vector<u8>,
    ) acquires House, Artwork, Canvas {
        let owner = signer::address_of(user);
        assert!(exists<Artwork>(token_addr), E_NOT_MAISON);
        assert!(object::owner(object::address_to_object<Token>(token_addr)) == owner, E_NOT_OWNER);
        let art = borrow_global_mut<Artwork>(token_addr);
        assert!(option::is_some(&art.mutator), E_NOT_EDITABLE);
        let edit = art.edits;
        let repaint = !vector::is_empty(&canvas);
        if (repaint) check_canvas(&canvas);
        let canvas_hash = hash::sha3_256(canvas);
        authorize(user, edit_message(canvas_hash, chain_id::get(), owner, token_addr, edit, name, description, uri,
                                     fee, expires), signature, fee, expires);
        art.edits = edit + 1;
        let m = option::borrow(&art.mutator);
        token::set_name(m, name);
        token::set_description(m, description);
        token::set_uri(m, uri);
        if (repaint) {
            borrow_global_mut<Canvas>(token_addr).data = canvas;
            event::emit(Painted { token: token_addr, hash: canvas_hash, edit: edit + 1 });
        };
        event::emit(Edited { token: token_addr, owner, edit, fee });
    }

    // ---------- 4. eliminazione di un conio ----------
    // CHI PUÒ ELIMINARE: SOLO il proprietario attuale del token. È l'unico controllo (E_NOT_OWNER)
    // e questa è l'unica funzione che usa il BurnRef: l'amministratore non ha nessuna strada per
    // eliminare un'opera altrui (decisione di Tommy dell'11 dic, che sostituisce quella del 10).

    /// Il proprietario attuale elimina la sua opera, per sempre. Non restituisce denaro.
    /// Toglie tutto quello che il contratto tiene per il token, poi il token stesso (oggetto compreso).
    /// L'id dell'opera passa da "minted" a "burned": non si conia di nuovo, nemmeno con una firma valida.
    /// Toglie anche la vendita del diritto di royalty, se c'è (i ritiri dal cassetto restano aperti).
    /// Studio v6: se la royalty del creatore è > 0, chi elimina deve essere anche il titolare del diritto
    /// (E_RIGHT_ELSEWHERE): le royalty future di un'altra persona non spariscono senza di lei. Vedi can_burn.
    public entry fun burn(owner: &signer, token_addr: address) acquires House, Artwork, Canvas, Drawer {
        let who = signer::address_of(owner);
        assert!(exists<Artwork>(token_addr), E_NOT_MAISON);
        assert!(object::owner(object::address_to_object<Token>(token_addr)) == who, E_NOT_OWNER);
        // Decisione di progetto (19 dic): se il diritto di royalty è di un'altra persona, chi possiede l'opera non
        // la elimina (le royalty future di quella persona sparirebbero). Con royalty del creatore a 0 il diritto
        // non rende nulla: si può eliminare.
        {
            let d = borrow_global<Drawer>(drawer_address(&borrow_global<Artwork>(token_addr).artwork_id));
            assert!(d.creator_bps == 0 || d.holder == who, E_RIGHT_ELSEWHERE);
        };
        let Artwork { artwork_id, commissioner: _, edits: _, mutator: _, burner } = move_from<Artwork>(token_addr);
        let Canvas { data: _ } = move_from<Canvas>(token_addr);  // lo spazio del disegno torna libero
        let house = borrow_global_mut<House>(@maison);
        table::remove(&mut house.minted, artwork_id);
        table::add(&mut house.burned, artwork_id, token_addr);
        let d = borrow_global_mut<Drawer>(drawer_address(&artwork_id));
        if (option::is_some(&d.listing)) {
            d.listing = option::none();
            d.reserved = option::none();
            event::emit(RightUnlisted { artwork_id, holder: d.holder });
        };
        token::burn(burner);
        event::emit(Burned { token: token_addr, artwork_id, owner: who });
    }

    // ---------- 5. royalty: il cassetto di ogni opera ----------

    fun drawer_seed(artwork_id: &String): vector<u8> {
        let seed = DRAWER_SEED;
        vector::append(&mut seed, *string::bytes(artwork_id));
        seed
    }

    fun house_address(): address { object::create_object_address(&@maison, HOUSE_SEED) }

    fun drawer_address(artwork_id: &String): address {
        object::create_object_address(&house_address(), drawer_seed(artwork_id))
    }

    // Il cassetto di un'opera coniata (anche se eliminata), oppure E_NOT_MAISON.
    fun drawer_checked(artwork_id: &String): address {
        let drawer = drawer_address(artwork_id);
        assert!(exists<Drawer>(drawer), E_NOT_MAISON);
        drawer
    }

    fun apt(): Object<Metadata> { object::address_to_object<Metadata>(@aptos_fungible_asset) }

    // Solo APT: una moneta qualunque potrebbe avere codice suo (saldi finti, conti congelati)
    // e far dire al contratto cifre false o bloccare la parte dell'altro.
    fun balance_of(drawer: address): u64 { primary_fungible_store::balance(drawer, apt()) }

    // Quanto spetta adesso (titolare, Maison), con i conti cumulativi:
    // Maison = totale arrivato × sua quota ÷ somma delle quote (per difetto) − quanto ha già preso;
    // titolare = tutto il resto del saldo (l'arrotondamento va a lui). Le due parti sommano al saldo.
    fun dues(d: &Drawer, balance: u64): (u64, u64) {
        let total = (balance as u128) + d.taken_maison + d.taken_holder;
        let maison_all = total * (d.maison_bps as u128) / ((d.maison_bps + d.creator_bps) as u128);
        let maison = if (maison_all > d.taken_maison) maison_all - d.taken_maison else 0;
        if (maison > (balance as u128)) maison = (balance as u128);  // non succede: difesa in più
        let maison = (maison as u64);
        (balance - maison, maison)
    }

    // Esce dal cassetto quanto spetta: al titolare se with_holder, sempre alla Maison (amministratore
    // di adesso). Non si ferma se non c'è niente; l'evento solo se è uscito qualcosa.
    fun settle(drawer: address, with_holder: bool, by: address): (u64, u64) acquires House, Drawer {
        let balance = balance_of(drawer);
        let d = borrow_global_mut<Drawer>(drawer);
        let (to_holder, to_maison) = dues(d, balance);
        if (!with_holder) to_holder = 0;
        if (to_holder == 0 && to_maison == 0) return (0, 0);
        // prima i conti, poi il denaro
        d.taken_holder = d.taken_holder + (to_holder as u128);
        d.taken_maison = d.taken_maison + (to_maison as u128);
        let admin = borrow_global<House>(@maison).admin;
        let from = object::generate_signer_for_extending(&d.extend);
        if (to_maison > 0) primary_fungible_store::transfer(&from, apt(), admin, to_maison);
        if (to_holder > 0) primary_fungible_store::transfer(&from, apt(), d.holder, to_holder);
        event::emit(RoyaltyWithdrawn {
            artwork_id: d.artwork_id, drawer, asset: @aptos_fungible_asset, admin, to_maison,
            holder: d.holder, to_holder, by,
        });
        (to_holder, to_maison)
    }

    /// SOLO il titolare del diritto di royalty: ritira quanto gli spetta e, nella stessa transazione,
    /// manda la quota della Maison all'amministratore di adesso. Dopo, il cassetto è vuoto.
    /// asset: solo APT (0xa), come nella versione 4. Funziona anche dopo l'eliminazione e in pausa.
    public entry fun withdraw_royalties(
        caller: &signer, artwork_id: String, asset: Object<Metadata>,
    ) acquires House, Drawer {
        let drawer = drawer_checked(&artwork_id);
        assert!(object::object_address(&asset) == @aptos_fungible_asset, E_ONLY_APT);
        let who = signer::address_of(caller);
        assert!(borrow_global<Drawer>(drawer).holder == who, E_NOT_HOLDER);
        let (to_holder, to_maison) = settle(drawer, true, who);
        assert!(to_holder + to_maison > 0, E_NOTHING_TO_WITHDRAW);
    }

    /// L'amministratore ritira SOLO la quota della Maison (quella del titolare resta nel cassetto):
    /// così la Maison non resta ferma se un titolare non ritira mai. Anche dopo l'eliminazione e in pausa.
    public entry fun withdraw_maison_royalties(admin: &signer, artwork_id: String) acquires House, Drawer {
        check_admin(admin);
        let drawer = drawer_checked(&artwork_id);
        let (_, to_maison) = settle(drawer, false, signer::address_of(admin));
        assert!(to_maison > 0, E_NOTHING_TO_WITHDRAW);
    }

    // ---------- 6. il diritto di royalty: vendita a prezzo fisso ----------
    // Il titolare (il creatore, o chi l'ha comprato) lo può vendere finché l'opera non è eliminata.
    // È l'UNICA strada per cambiare titolare (niente regali: l'1% non si aggira); chi cambia wallet
    // lo vende a se stesso. Prima del cambio il cassetto si salda: quanto è maturato fin lì va al
    // vecchio titolare (e alla Maison la sua quota); il nuovo riceve solo le royalty future.

    fun check_holder(holder: &signer, drawer: address) acquires Drawer {
        assert!(borrow_global<Drawer>(drawer).holder == signer::address_of(holder), E_NOT_HOLDER);
    }

    fun check_not_burned(artwork_id: &String) acquires House {
        assert!(!table::contains(&borrow_global<House>(@maison).burned, *artwork_id), E_ARTWORK_BURNED);
    }

    // Toglie la vendita (se c'è) e cambia il titolare.
    fun change_holder(drawer: address, to: address) acquires Drawer {
        let d = borrow_global_mut<Drawer>(drawer);
        if (option::is_some(&d.listing)) {
            d.listing = option::none();
            d.reserved = option::none();
            event::emit(RightUnlisted { artwork_id: d.artwork_id, holder: d.holder });
        };
        d.holder = to;
    }

    /// Mette in vendita il diritto a un prezzo fisso in octas (o cambia il prezzo). Niente aste.
    public entry fun list_right(holder: &signer, artwork_id: String, price: u64) acquires House, Drawer {
        let drawer = drawer_checked(&artwork_id);
        check_holder(holder, drawer);
        check_not_burned(&artwork_id);
        assert!(price >= MIN_RIGHT_PRICE && price <= MAX_RIGHT_PRICE, E_BAD_PRICE);
        let d = borrow_global_mut<Drawer>(drawer);
        d.listing = option::some(price);
        d.reserved = option::none();       // una vendita per tutti toglie una riserva di prima
        event::emit(RightListed { artwork_id, holder: signer::address_of(holder), price });
    }

    /// Studio v6 (19 dic): vendita RISERVATA a un solo indirizzo, allo stesso prezzo minimo e con la stessa 1%
    /// alla Maison. La usa il titolare quando vuole vendere a una persona sola, e il sito quando il titolare accetta
    /// un'offerta: l'offerta non blocca APT da nessuna parte (il contratto non custodisce niente), la compera la
    /// completa chi ha offerto con buy_right. Sostituisce una vendita di prima; unlist_right la toglie.
    public entry fun list_right_to(holder: &signer, artwork_id: String, price: u64, buyer: address)
    acquires House, Drawer {
        let drawer = drawer_checked(&artwork_id);
        check_holder(holder, drawer);
        check_not_burned(&artwork_id);
        assert!(price >= MIN_RIGHT_PRICE && price <= MAX_RIGHT_PRICE, E_BAD_PRICE);
        let who = signer::address_of(holder);
        assert!(buyer != @0x0 && buyer != NOBODY && buyer != drawer && buyer != who, E_BAD_BUYER);
        let d = borrow_global_mut<Drawer>(drawer);
        d.listing = option::some(price);
        d.reserved = option::some(buyer);
        event::emit(RightListed { artwork_id, holder: who, price });
        event::emit(RightReserved { artwork_id, holder: who, price, buyer });
    }

    /// Toglie il diritto dalla vendita.
    public entry fun unlist_right(holder: &signer, artwork_id: String) acquires Drawer {
        let drawer = drawer_checked(&artwork_id);
        check_holder(holder, drawer);
        let d = borrow_global_mut<Drawer>(drawer);
        assert!(option::is_some(&d.listing), E_NOT_LISTED);
        d.listing = option::none();
        d.reserved = option::none();
        event::emit(RightUnlisted { artwork_id, holder: signer::address_of(holder) });
    }

    /// Compra il diritto al prezzo in vendita. price = il prezzo che il compratore ha visto: se nel
    /// frattempo il titolare l'ha cambiato, si ferma. 1% alla Maison (per difetto), il resto al venditore.
    public entry fun buy_right(buyer: &signer, artwork_id: String, price: u64) acquires House, Drawer {
        let drawer = drawer_checked(&artwork_id);
        check_not_burned(&artwork_id);     // burn toglie già la vendita: questo è un controllo in più
        let who = signer::address_of(buyer);
        let (seller, listing, reserved) = {
            let d = borrow_global<Drawer>(drawer);
            (d.holder, d.listing, d.reserved)
        };
        assert!(option::is_some(&listing), E_NOT_LISTED);
        assert!(*option::borrow(&listing) == price, E_WRONG_PRICE);
        assert!(option::is_none(&reserved) || *option::borrow(&reserved) == who, E_RESERVED);
        assert!(who != seller, E_SAME_HOLDER);
        settle(drawer, true, who);         // il maturato al venditore, prima del cambio
        change_holder(drawer, who);        // toglie anche la vendita
        let fee = (((price as u128) * (RIGHT_FEE_BPS as u128) / (BPS as u128)) as u64);
        let to_seller = price - fee;
        let admin = borrow_global<House>(@maison).admin;
        if (fee > 0) aptos_account::transfer(buyer, admin, fee);
        aptos_account::transfer(buyer, seller, to_seller);
        event::emit(RightSold { artwork_id, seller, buyer: who, price, fee, admin, to_seller });
    }

    // ---------- 7. soffitta: oggetti propri all'indirizzo di nessuno ----------

    /// Manda in soffitta (0xfff...f, per sempre: nessuno lo può riprendere) fino a 50 oggetti
    /// posseduti DIRETTAMENTE da chi firma: NFT di qualunque collezione, standard degli oggetti.
    /// Tutto o niente: se uno non va, si ferma l'intera transazione.
    /// Le opere vive di questo contratto no: per quelle c'è burn, che libera anche lo spazio.
    public entry fun send_to_attic(owner: &signer, objects: vector<address>) {
        let n = vector::length(&objects);
        assert!(n > 0 && n <= MAX_ATTIC, E_BAD_BATCH);
        let who = signer::address_of(owner);
        let i = 0;
        while (i < n) {
            let a = *vector::borrow(&objects, i);
            assert!(object::is_object(a), E_NOT_OBJECT);
            assert!(!exists<Artwork>(a), E_IS_ARTWORK);
            let o = object::address_to_object<ObjectCore>(a);
            assert!(object::owner(o) == who, E_NOT_OWNER);
            assert!(object::ungated_transfer_allowed(o), E_NOT_TRANSFERABLE);
            // con la "lapide" di object::burn chi l'aveva potrebbe riprenderselo (revisione R-1): rifiutato
            assert!(!object::is_burnt(o), E_NOT_TRANSFERABLE);
            object::transfer(owner, o, NOBODY);
            i = i + 1;
        };
        event::emit(SentToAttic { owner: who, objects });
    }

    // ---------- amministrazione: pausa, chiave del sito e passaggio di consegne ----------

    fun check_admin(admin: &signer) acquires House {
        assert!(signer::address_of(admin) == borrow_global<House>(@maison).admin, E_NOT_ADMIN);
    }

    /// Ferma (o riapre) start_work, mint ed edit. Non ferma MAI: refund, burn, i ritiri delle royalty,
    /// vendita del diritto, soffitta, set_signer_key, offer_admin, accept_admin.
    public entry fun set_paused(admin: &signer, paused: bool) acquires House {
        check_admin(admin);
        borrow_global_mut<House>(@maison).paused = paused;
        event::emit(PausedChanged { by: signer::address_of(admin), paused });
    }

    /// Mette in pausa: l'amministratore o il guardiano. È TUTTO quello che il guardiano può fare:
    /// la pausa la toglie solo l'amministratore (set_paused), e in pausa nessuno perde niente
    /// (rimborsi, eliminazioni e ritiri restano aperti). Serve per reagire in fretta, per esempio
    /// con una chiave tenuta su un sistema di controllo automatico, senza darle altri poteri.
    public entry fun pause(caller: &signer) acquires House {
        let who = signer::address_of(caller);
        let house = borrow_global_mut<House>(@maison);
        assert!(who == house.admin || house.guardian == option::some(who), E_NOT_GUARDIAN);
        house.paused = true;
        event::emit(PausedChanged { by: who, paused: true });
    }

    /// L'amministratore sceglie (o cambia) il guardiano. Il guardiano NON cambia da solo al
    /// passaggio di consegne: resta finché il nuovo amministratore non lo cambia o lo toglie.
    public entry fun set_guardian(admin: &signer, guardian: address) acquires House {
        check_admin(admin);
        borrow_global_mut<House>(@maison).guardian = option::some(guardian);
        event::emit(GuardianChanged { admin: signer::address_of(admin), guardian: option::some(guardian) });
    }

    public entry fun clear_guardian(admin: &signer) acquires House {
        check_admin(admin);
        borrow_global_mut<House>(@maison).guardian = option::none();
        event::emit(GuardianChanged { admin: signer::address_of(admin), guardian: option::none() });
    }

    /// Cambia la chiave del sito (se quella vecchia fosse compromessa).
    public entry fun set_signer_key(admin: &signer, key: vector<u8>) acquires House {
        check_admin(admin);
        let pk = ed25519::new_unvalidated_public_key_from_bytes(key);
        assert!(option::is_some(&ed25519::public_key_validate(&pk)), E_BAD_KEY);
        borrow_global_mut<House>(@maison).signer_key = key;
        event::emit(SignerKeyChanged { admin: signer::address_of(admin), key });
    }

    /// Passaggio dell'amministrazione in due tempi: un indirizzo sbagliato non blocca nulla.
    public entry fun offer_admin(admin: &signer, new_admin: address) acquires House {
        check_admin(admin);
        borrow_global_mut<House>(@maison).pending_admin = option::some(new_admin);
        event::emit(AdminOffered { admin: signer::address_of(admin), new_admin });
    }

    public entry fun accept_admin(new_admin: &signer) acquires House {
        let house = borrow_global_mut<House>(@maison);
        let who = signer::address_of(new_admin);
        assert!(house.pending_admin == option::some(who), E_NOT_PENDING);
        let old_admin = house.admin;
        house.admin = who;
        house.pending_admin = option::none();
        event::emit(AdminChanged { old_admin, new_admin: who });
    }

    // ---------- letture ----------

    #[view]
    public fun admin(): address acquires House { borrow_global<House>(@maison).admin }

    #[view]
    /// Il disegno di un'opera: 0x01 + zlib(SVG). Basta decomprimerlo per avere lo SVG.
    public fun canvas_of(token_addr: address): vector<u8> acquires Canvas {
        assert!(exists<Canvas>(token_addr), E_NOT_MAISON);
        borrow_global<Canvas>(token_addr).data
    }

    #[view]
    public fun is_paused(): bool acquires House { borrow_global<House>(@maison).paused }

    #[view]
    /// Chi può mettere in pausa oltre all'amministratore (none = nessuno).
    public fun guardian(): Option<address> acquires House { borrow_global<House>(@maison).guardian }

    #[view]
    /// L'indirizzo del cassetto delle royalty di un'opera (esiste dal conio; resta dopo l'eliminazione).
    public fun drawer_of(artwork_id: String): address { drawer_address(&artwork_id) }

    #[view]
    /// (cassetto, primo creatore, punti base della Maison, punti base del creatore, titolare del diritto)
    /// di un'opera coniata (anche eliminata).
    public fun royalty_info(artwork_id: String): (address, address, u64, u64, address) acquires Drawer {
        let drawer = drawer_checked(&artwork_id);
        let d = borrow_global<Drawer>(drawer);
        (drawer, d.creator, d.maison_bps, d.creator_bps, d.holder)
    }

    #[view]
    /// Vero se `who` può eliminare l'opera adesso (studio v6): possiede il token e il diritto di royalty è suo,
    /// oppure la royalty del creatore è 0. Falso per un indirizzo che non è un'opera viva di questo contratto.
    public fun can_burn(token_addr: address, who: address): bool acquires Artwork, Drawer {
        if (!exists<Artwork>(token_addr)) return false;
        if (object::owner(object::address_to_object<Token>(token_addr)) != who) return false;
        let d = borrow_global<Drawer>(drawer_address(&borrow_global<Artwork>(token_addr).artwork_id));
        d.creator_bps == 0 || d.holder == who
    }

    #[view]
    /// Quanto si ritirerebbe adesso: (al titolare, alla Maison), in octas di APT.
    public fun royalty_due(artwork_id: String): (u64, u64) acquires Drawer {
        let drawer = drawer_checked(&artwork_id);
        dues(borrow_global<Drawer>(drawer), balance_of(drawer))
    }

    #[view]
    /// Conti del cassetto: (già usciti verso la Maison, già usciti verso i titolari), in octas.
    /// Totale mai arrivato = questi due + il saldo del cassetto.
    public fun royalty_taken(artwork_id: String): (u128, u128) acquires Drawer {
        let d = borrow_global<Drawer>(drawer_checked(&artwork_id));
        (d.taken_maison, d.taken_holder)
    }

    #[view]
    /// Prezzo in vendita del diritto di royalty (none = non in vendita).
    public fun right_listing(artwork_id: String): Option<u64> acquires Drawer {
        borrow_global<Drawer>(drawer_checked(&artwork_id)).listing
    }

    #[view]
    /// v6: a chi è riservata la vendita del diritto (none = a chiunque, o non in vendita).
    public fun right_reserved_for(artwork_id: String): Option<address> acquires Drawer {
        borrow_global<Drawer>(drawer_checked(&artwork_id)).reserved
    }

    #[view]
    public fun pending_admin(): Option<address> acquires House { borrow_global<House>(@maison).pending_admin }

    #[view]
    /// Chiave pubblica del sito in uso (vuota = non ancora impostata).
    public fun signer_key(): vector<u8> acquires House { borrow_global<House>(@maison).signer_key }

    #[view]
    /// Chi ha pagato l'inizio lavoro di una commissione (none = non pagata, oppure rimborsata).
    public fun work_paid(commission_id: String): Option<address> acquires House {
        let t = &borrow_global<House>(@maison).started;
        if (!table::contains(t, commission_id)) return option::none();
        let c = table::borrow(t, commission_id);
        if (c.state == STATE_REFUNDED) option::none() else option::some(c.payer)
    }

    #[view]
    /// true = l'inizio lavoro di questa commissione è stato restituito.
    public fun work_refunded(commission_id: String): bool acquires House {
        let t = &borrow_global<House>(@maison).started;
        table::contains(t, commission_id) && table::borrow(t, commission_id).state == STATE_REFUNDED
    }

    #[view]
    /// (chi ha pagato, cifra in octas, stato: 0 pagata, 1 coniata, 2 rimborsata) di una commissione.
    public fun commission_info(commission_id: String): (address, u64, u8) acquires House {
        let t = &borrow_global<House>(@maison).started;
        assert!(table::contains(t, commission_id), E_NO_COMMISSION);
        let c = table::borrow(t, commission_id);
        (c.payer, c.fee, c.state)
    }

    #[view]
    public fun token_of(artwork_id: String): Option<address> acquires House {
        let t = &borrow_global<House>(@maison).minted;
        if (table::contains(t, artwork_id)) option::some(*table::borrow(t, artwork_id))
        else option::none()
    }

    #[view]
    /// Il token che un'opera eliminata aveva (none = mai eliminata).
    public fun burned_token(artwork_id: String): Option<address> acquires House {
        let t = &borrow_global<House>(@maison).burned;
        if (table::contains(t, artwork_id)) option::some(*table::borrow(t, artwork_id))
        else option::none()
    }

    #[view]
    /// true = questo indirizzo è un'opera viva di Maison.apt (false anche dopo l'eliminazione).
    public fun is_artwork(token_addr: address): bool { exists<Artwork>(token_addr) }

    #[view]
    /// L'id dell'opera di un token Maison.apt.
    public fun artwork_id_of(token_addr: address): String acquires Artwork {
        assert!(exists<Artwork>(token_addr), E_NOT_MAISON);
        borrow_global<Artwork>(token_addr).artwork_id
    }

    #[view]
    /// (primo creatore, modificabile, numero di modifiche) di un token Maison.apt.
    public fun artwork_info(token_addr: address): (address, bool, u64) acquires Artwork {
        assert!(exists<Artwork>(token_addr), E_NOT_MAISON);
        let a = borrow_global<Artwork>(token_addr);
        (a.commissioner, option::is_some(&a.mutator), a.edits)
    }

    #[test_only]
    public fun init_for_test(publisher: &signer) { init_module(publisher) }

    // Gli eventi come li emette il contratto, per controllarli nei test.
    #[test_only]
    public fun refunded_event(commission_id: String, payer: address, fee: u64, admin: address): Refunded {
        Refunded { commission_id, payer, fee, admin }
    }

    #[test_only]
    public fun burned_event(token: address, artwork_id: String, owner: address): Burned {
        Burned { token, artwork_id, owner }
    }

    #[test_only]
    public fun royalty_withdrawn_event(
        artwork_id: String, asset: address, admin: address, to_maison: u64, holder: address, to_holder: u64,
        by: address,
    ): RoyaltyWithdrawn {
        let drawer = drawer_address(&artwork_id);
        RoyaltyWithdrawn { artwork_id, drawer, asset, admin, to_maison, holder, to_holder, by }
    }

    #[test_only]
    public fun right_listed_event(artwork_id: String, holder: address, price: u64): RightListed {
        RightListed { artwork_id, holder, price }
    }

    #[test_only]
    public fun right_reserved_event(artwork_id: String, holder: address, price: u64, buyer: address): RightReserved {
        RightReserved { artwork_id, holder, price, buyer }
    }

    #[test_only]
    public fun right_unlisted_event(artwork_id: String, holder: address): RightUnlisted {
        RightUnlisted { artwork_id, holder }
    }

    #[test_only]
    public fun right_sold_event(
        artwork_id: String, seller: address, buyer: address, price: u64, fee: u64, admin: address, to_seller: u64,
    ): RightSold {
        RightSold { artwork_id, seller, buyer, price, fee, admin, to_seller }
    }

    #[test_only]
    public fun sent_to_attic_event(owner: address, objects: vector<address>): SentToAttic {
        SentToAttic { owner, objects }
    }

    #[test_only]
    public fun painted_event(token: address, hash: vector<u8>, edit: u64): Painted { Painted { token, hash, edit } }

    #[test_only]
    public fun paused_event(by: address, paused: bool): PausedChanged { PausedChanged { by, paused } }

    #[test_only]
    public fun guardian_event(admin: address, guardian: Option<address>): GuardianChanged {
        GuardianChanged { admin, guardian }
    }

    #[test_only]
    public fun minted_event(
        token: address, artwork_id: String, commission_id: String, owner: address, editable: bool,
        royalty_bps: u64, fee: u64,
    ): Minted {
        let drawer = drawer_address(&artwork_id);
        Minted { token, artwork_id, commission_id, owner, editable, royalty_bps,
                 maison_bps: MAISON_ROYALTY_BPS, drawer, fee }
    }
}
