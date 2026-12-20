/// Maison.apt, mercato: ASTA. Asta all'inglese a tempo, in APT.
///
/// Il venditore mette il token in un deposito con prezzo di riserva, inizio, fine e rilancio
/// minimo. Ogni puntata entra nel deposito dell'asta e chi viene superato è rimborsato subito,
/// nella stessa transazione. Finita l'asta CHIUNQUE può chiuderla: token al vincitore, APT al
/// venditore meno royalty e commissione. Senza puntate il token torna al venditore. Il venditore
/// può annullare solo finché non c'è nessuna puntata.
///
/// Tempi: si punta con inizio <= adesso < fine; si chiude con adesso >= fine. Nel secondo esatto
/// della fine la puntata è rifiutata e la chiusura è permessa.
///
/// I tempi li decide il VENDITORE alla creazione: durata, rilancio minimo, finestra di
/// prolungamento e prolungamento massimo totale. Il contratto tiene solo limiti di sicurezza.
/// Prolungamento (contro le puntate all'ultimo secondo): una puntata negli ultimi `extension`
/// secondi sposta la fine di altri `extension` secondi; i prolungamenti sommati non superano
/// mai `max_extra`, quindi l'asta finisce di sicuro. `extension` 0 = fine fissa.
///
/// Questo modulo è anche il motore dell'asta in diretta (maison_market::live), che permette
/// durate molto più brevi e il "compra subito".
module maison_market::auction {
    use std::signer;
    use aptos_framework::aptos_account;
    use aptos_framework::event;
    use aptos_framework::object::{Self, Object};
    use aptos_framework::timestamp;
    use aptos_token_objects::token::Token;
    use maison_market::house;

    friend maison_market::live;

    /// Prezzo di riserva a zero.
    const E_ZERO_PRICE: u64 = 1;
    /// Rilancio minimo a zero.
    const E_ZERO_INCREMENT: u64 = 2;
    /// Inizio, fine o durata non validi.
    const E_BAD_TIME: u64 = 3;
    /// Asta inesistente (o già chiusa).
    const E_NO_AUCTION: u64 = 4;
    /// Asta non ancora iniziata.
    const E_NOT_STARTED: u64 = 5;
    /// Asta finita: non si punta più.
    const E_ENDED: u64 = 6;
    /// Asta non ancora finita: non si può chiudere.
    const E_NOT_ENDED: u64 = 7;
    /// Puntata troppo bassa.
    const E_BID_TOO_LOW: u64 = 8;
    /// Il venditore non può puntare né comprare la propria asta.
    const E_SELF: u64 = 9;
    /// Solo il venditore.
    const E_NOT_SELLER: u64 = 10;
    /// C'è già una puntata: l'asta non si annulla più.
    const E_HAS_BIDS: u64 = 11;
    /// Quest'asta non ha il "compra subito".
    const E_NO_BUY_NOW: u64 = 12;
    /// Il prezzo "compra subito" supera il massimo che il compratore ha accettato.
    const E_PRICE_CHANGED: u64 = 13;
    /// Finestra di prolungamento o prolungamento massimo fuori dai limiti.
    const E_BAD_EXTENSION: u64 = 14;
    /// bid_up_to: il massimo è sotto la cifra chiesta.
    const E_BAD_MAX: u64 = 15;
    /// Rilancio minimo più alto della riserva (red team 19 dic: la "trappola del rilancio").
    const E_INCREMENT_TOO_HIGH: u64 = 16;

    // Perché una puntata di bid_up_to non è entrata (evento BidMissed). Sono le "corse": qualcosa
    // è cambiato fra il tocco di chi punta e l'esecuzione, e non è colpa sua.
    const MISSED_OUTBID: u8 = 1;     // il minimo è salito oltre il suo massimo
    const MISSED_ENDED: u8 = 2;      // l'asta è finita nel frattempo
    const MISSED_CLOSED: u8 = 3;     // l'asta è stata chiusa o comprata subito nel frattempo

    const RECENT_BIDS: u64 = 30;     // le ultime puntate tenute nell'asta, per la sala

    const MIN_DURATION: u64 = 3600;             // 1 ora
    const MAX_DURATION: u64 = 30 * 86400;       // 30 giorni
    const MAX_START_DELAY: u64 = 30 * 86400;    // l'inizio al più fra 30 giorni
    // Limiti di sicurezza del prolungamento, uguali per asta a tempo e in diretta.
    const MAX_EXTENSION: u64 = 3600;            // finestra: al più 1 ora (e mai più della durata)
    const MAX_EXTRA: u64 = 86400;               // prolungamenti sommati: al più 24 ore

    // Dentro l'oggetto-deposito dell'asta (token e venditore stanno in house::Escrow; gli APT
    // della puntata più alta stanno nel deposito APT dello stesso oggetto).
    #[resource_group_member(group = aptos_framework::object::ObjectGroup)]
    struct Auction has key {
        reserve: u64,                  // prima puntata minima
        min_increment: u64,
        start: u64,
        end: u64,                      // si allunga con le puntate degli ultimi secondi
        extension: u64,                // finestra e passo del prolungamento, in secondi (0 = non c'è)
        max_end: u64,                  // oltre qui la fine non va mai
        buy_now: u64,                  // prezzo "compra subito" (0 = non c'è)
        fee_bps: u64,                  // commissione della Casa alla nascita dell'asta
        bidder: address,               // chi ha la puntata più alta (vale solo se bid > 0)
        bid: u64,                      // puntata più alta, custodita nel deposito (0 = nessuna)
        recent: vector<BidLog>,        // le ultime RECENT_BIDS puntate, dalla più vecchia
    }

    // Una puntata entrata: la sala la mostra in tempo reale, anche se fatta fuori dal sito.
    struct BidLog has copy, drop, store {
        bidder: address,
        amount: u64,
        time: u64,
    }

    #[event]
    struct AuctionCreated has drop, store {
        auction: address, token: address, seller: address, reserve: u64, min_increment: u64,
        start: u64, end: u64, extension: u64, max_extra: u64, max_end: u64, buy_now: u64, fee_bps: u64,
    }

    #[event]
    struct BidPlaced has drop, store {
        auction: address, bidder: address, amount: u64, end: u64,
        refunded: address, refund: u64,
    }

    // Una puntata di bid_up_to che NON è entrata (vedi MISSED_*): la transazione riesce, nessun
    // APT si muove, la fine non cambia. `min_bid` = il minimo in quel momento (0 se chiusa).
    #[event]
    struct BidMissed has drop, store {
        auction: address, bidder: address, amount: u64, max_amount: u64, min_bid: u128, reason: u8,
    }

    #[event]
    struct AuctionSettled has drop, store {
        auction: address, token: address, seller: address, winner: address, price: u64,
        royalty_payee: address, royalty: u64, fee: u64, bought_now: bool,
    }

    // Asta chiusa senza vendita: annullata o finita senza puntate (il token è tornato al
    // venditore, `refund` = 0), oppure opera non più consegnabile (`refund` = puntata restituita
    // per intero a `refunded`; oggi irraggiungibile, vedi settle).
    #[event]
    struct AuctionClosed has drop, store {
        auction: address, token: address, seller: address, refunded: address, refund: u64,
    }

    // ---------- creazione ----------

    /// Asta a tempo. `start` = 0 (o nel passato) per iniziare subito. Durata (`end - start`) fra
    /// 1 ora e 30 giorni. `extension` e `max_extra` in secondi: vedi `open`. `max_fee_bps`: la
    /// commissione della Casa che il venditore ha visto; se è stata alzata, la creazione fallisce.
    /// L'indirizzo dell'asta è nell'evento AuctionCreated.
    public entry fun create(
        seller: &signer, token: Object<Token>, reserve: u64, min_increment: u64,
        start: u64, end: u64, extension: u64, max_extra: u64, max_fee_bps: u64,
    ) {
        let now = timestamp::now_seconds();
        if (start < now) start = now;
        assert!(start - now <= MAX_START_DELAY, E_BAD_TIME);
        assert!(end > start && end - start >= MIN_DURATION && end - start <= MAX_DURATION, E_BAD_TIME);
        open(seller, token, reserve, min_increment, start, end, extension, max_extra, 0, max_fee_bps);
    }

    // Usata da `create` e da live::create, che hanno già controllato inizio e durata.
    // Limiti comuni, pensati perché un'asta finisca sempre e non sorprenda chi punta:
    // - riserva e rilancio minimo > 0 (un rilancio a zero permetterebbe di superare con la
    //   stessa cifra, all'infinito);
    // - finestra `extension`: da 0 (nessun prolungamento, fine fissa) a 1 ora, e mai più lunga
    //   dell'asta stessa (altrimenti OGNI puntata, anche la prima, sposterebbe la fine);
    // - `max_extra`: tetto alla somma dei prolungamenti, al più 24 ore; almeno una finestra se
    //   il prolungamento c'è, 0 se non c'è (un tetto senza prolungamento sarebbe un errore).
    public(friend) fun open(
        seller: &signer, token: Object<Token>, reserve: u64, min_increment: u64,
        start: u64, end: u64, extension: u64, max_extra: u64, buy_now: u64, max_fee_bps: u64,
    ) {
        assert!(reserve > 0, E_ZERO_PRICE);
        assert!(min_increment > 0, E_ZERO_INCREMENT);
        // Mai oltre la riserva (red team 19 dic): con riserva 0,1 e rilancio 500 APT, chi puntava 0,1 poteva
        // pagare 500,1 se qualcuno puntava un attimo prima (bid_up_to sale al minimo nuovo). Con il tetto il
        // primo rilancio costa al più quanto la riserva stessa.
        assert!(min_increment <= reserve, E_INCREMENT_TOO_HIGH);
        assert!(start < end, E_BAD_TIME);
        assert!(extension <= MAX_EXTENSION && extension <= end - start, E_BAD_EXTENSION);
        assert!(max_extra <= MAX_EXTRA, E_BAD_EXTENSION);
        assert!(if (extension == 0) max_extra == 0 else max_extra >= extension, E_BAD_EXTENSION);
        let max_end = end + max_extra;
        let (escrow, fee_bps) = house::open_escrow(seller, token, max_fee_bps);
        move_to(&escrow, Auction {
            reserve, min_increment, start, end, extension, max_end, buy_now,
            fee_bps, bidder: @0x0, bid: 0, recent: vector[],
        });
        event::emit(AuctionCreated {
            auction: signer::address_of(&escrow), token: object::object_address(&token),
            seller: signer::address_of(seller), reserve, min_increment, start, end, extension,
            max_extra, max_end, buy_now, fee_bps,
        });
    }

    // ---------- puntate ----------

    /// Punta `amount` APT (l'intera puntata, non la differenza). Gli APT entrano nel deposito
    /// dell'asta; chi aveva la puntata più alta è rimborsato subito.
    /// Se l'asta ha il "compra subito" e la puntata lo raggiunge o lo supera, vale come "compra
    /// subito": chi punta paga quel prezzo (non di più) e l'asta si chiude all'istante.
    /// La pausa del mercato NON ferma le puntate: un'asta aperta finisce con le sue regole.
    public entry fun bid(bidder: &signer, auction: address, amount: u64) acquires Auction {
        assert!(exists<Auction>(auction), E_NO_AUCTION);
        let buy_now_price = borrow_global<Auction>(auction).buy_now;
        if (buy_now_price > 0 && amount >= buy_now_price) {
            buy_now(bidder, auction, amount);
            return
        };
        let who = signer::address_of(bidder);
        let (_, seller) = house::escrow_info(auction);
        assert!(who != seller, E_SELF);
        let a = borrow_global_mut<Auction>(auction);
        let now = timestamp::now_seconds();
        assert!(now >= a.start, E_NOT_STARTED);
        assert!(now < a.end, E_ENDED);
        // Somma in u128: nessun overflow anche con puntate vicine al massimo di u64.
        let enough = if (a.bid == 0) amount >= a.reserve
                     else (amount as u128) >= (a.bid as u128) + (a.min_increment as u128);
        assert!(enough, E_BID_TOO_LOW);

        // Contro le puntate all'ultimo secondo: una puntata negli ultimi `extension` secondi
        // sposta la fine di altri `extension` secondi, mai oltre `max_end`.
        if (a.end - now <= a.extension) {
            let end = a.end + a.extension;
            a.end = if (end > a.max_end) a.max_end else end;
        };
        let (refunded, refund) = (a.bidder, a.bid);
        a.bidder = who;
        a.bid = amount;
        a.recent.push_back(BidLog { bidder: who, amount, time: now });
        if (a.recent.length() > RECENT_BIDS) { a.recent.remove(0); };
        let end = a.end;

        // Prima lo stato, poi gli APT: entra la puntata nuova, esce quella vecchia.
        aptos_account::transfer(bidder, auction, amount);
        // Rimborso diretto ("push"): su Aptos chi riceve APT non può rifiutarli né eseguire
        // codice, e `refunded` ha firmato una puntata, quindi è un account vero. Un puntatore
        // superato non può bloccare l'asta, e non deve tornare a ritirare nulla.
        if (refund > 0) aptos_account::transfer(&house::escrow_signer(auction), refunded, refund);
        event::emit(BidPlaced { auction, bidder: who, amount, end, refunded, refund });
    }

    /// Puntata SENZA errori di corsa (17 dic): la usano il sito e gli agenti.
    /// `amount` = la puntata voluta; `max_amount` = fin dove si accetta di salire se nel frattempo
    /// qualcuno ha rilanciato. Entra max(amount, minimo di adesso) se non supera `max_amount`.
    /// Se il minimo è salito oltre `max_amount`, o l'asta è finita, chiusa o comprata subito nel
    /// frattempo, la transazione RIESCE ma non punta: nessun APT si muove, la fine non cambia,
    /// esce l'evento BidMissed. Gli errori restano solo per ciò che non è una corsa (puntare la
    /// propria asta, prima dell'inizio, massimo sotto la cifra). Il "compra subito" scatta solo se
    /// `amount` lo raggiunge, o se il minimo stesso lo ha raggiunto (si paga il suo prezzo, mai di più).
    public entry fun bid_up_to(bidder: &signer, auction: address, amount: u64, max_amount: u64) acquires Auction {
        assert!(max_amount >= amount, E_BAD_MAX);
        let who = signer::address_of(bidder);
        if (!exists<Auction>(auction)) {
            event::emit(BidMissed { auction, bidder: who, amount, max_amount, min_bid: 0, reason: MISSED_CLOSED });
            return
        };
        let (_, seller) = house::escrow_info(auction);
        assert!(who != seller, E_SELF);
        let a = borrow_global<Auction>(auction);
        let now = timestamp::now_seconds();
        assert!(now >= a.start, E_NOT_STARTED);
        let need = if (a.bid == 0) (a.reserve as u128) else (a.bid as u128) + (a.min_increment as u128);
        if (now >= a.end) {
            event::emit(BidMissed { auction, bidder: who, amount, max_amount, min_bid: need, reason: MISSED_ENDED });
            return
        };
        let place = if ((amount as u128) > need) (amount as u128) else need;
        // Il "compra subito" PRIMA del confronto col massimo (red team 19 dic): se il minimo ha superato il
        // compra subito ma il massimo lo copre, si compra al prezzo del compra subito (mai di più).
        let buy_now_price = a.buy_now;
        if (buy_now_price > 0 && place >= (buy_now_price as u128) && max_amount >= buy_now_price) {
            buy_now(bidder, auction, buy_now_price);
            return
        };
        if (place > (max_amount as u128)) {
            event::emit(BidMissed { auction, bidder: who, amount, max_amount, min_bid: need, reason: MISSED_OUTBID });
            return
        };
        bid(bidder, auction, (place as u64));
    }

    // ---------- chiusura ----------

    /// Chiude un'asta finita. Può chiamarla chiunque; funziona anche in pausa. Una seconda
    /// chiamata fallisce perché l'asta non esiste più.
    public entry fun settle(auction: address) acquires Auction {
        assert!(exists<Auction>(auction), E_NO_AUCTION);
        assert!(timestamp::now_seconds() >= borrow_global<Auction>(auction).end, E_NOT_ENDED);
        let (token, seller) = house::escrow_info(auction);
        // Prima si toglie l'asta (non può essere chiusa due volte), poi si muovono APT e token.
        let a = move_from<Auction>(auction);
        if (!house::deliverable(auction)) {
            // Rete di sicurezza. Oggi un'opera in deposito non può sparire né bloccarsi; se un
            // giorno il framework o lo studio aprissero una strada, la puntata NON resta chiusa
            // nel deposito: torna intera a chi l'ha fatta e il deposito si cancella.
            if (a.bid > 0) aptos_account::transfer(&house::escrow_signer(auction), a.bidder, a.bid);
            house::discard(auction);
            event::emit(AuctionClosed { auction, token, seller, refunded: a.bidder, refund: a.bid });
        } else if (a.bid == 0) {
            house::close(auction, seller);
            event::emit(AuctionClosed { auction, token, seller, refunded: @0x0, refund: 0 });
        } else {
            let vault = house::escrow_signer(auction);
            let (royalty_payee, royalty, fee) = house::pay(
                &vault, object::address_to_object<Token>(token), seller, a.bid, a.fee_bps);
            house::close(auction, a.bidder);
            event::emit(AuctionSettled {
                auction, token, seller, winner: a.bidder, price: a.bid, royalty_payee, royalty, fee,
                bought_now: false,
            });
        };
        let Auction { .. } = a;
    }

    /// Il venditore annulla: solo finché non c'è nessuna puntata. Funziona anche in pausa.
    public entry fun cancel(seller: &signer, auction: address) acquires Auction {
        assert!(exists<Auction>(auction), E_NO_AUCTION);
        let (token, owner) = house::escrow_info(auction);
        assert!(signer::address_of(seller) == owner, E_NOT_SELLER);
        assert!(borrow_global<Auction>(auction).bid == 0, E_HAS_BIDS);
        let Auction { .. } = move_from<Auction>(auction);
        house::close(auction, owner);
        event::emit(AuctionClosed { auction, token, seller: owner, refunded: @0x0, refund: 0 });
    }

    // "Compra subito" (entry in maison_market::live; ci arriva anche `bid` con una puntata che
    // raggiunge quel prezzo): paga il prezzo pieno, l'asta finisce, chi aveva la puntata più
    // alta è rimborsato. La puntata più alta è sempre SOTTO quel prezzo (una puntata che lo
    // raggiunge chiude l'asta), quindi nessuno compra a meno di quanto un altro ha già offerto.
    // `max_price`: il massimo che chi compra accetta di pagare. La pausa non lo ferma.
    public(friend) fun buy_now(buyer: &signer, auction: address, max_price: u64) acquires Auction {
        assert!(exists<Auction>(auction), E_NO_AUCTION);
        let who = signer::address_of(buyer);
        let (token, seller) = house::escrow_info(auction);
        assert!(who != seller, E_SELF);
        let a = move_from<Auction>(auction);
        let now = timestamp::now_seconds();
        assert!(now >= a.start, E_NOT_STARTED);
        assert!(now < a.end, E_ENDED);
        assert!(a.buy_now > 0, E_NO_BUY_NOW);
        assert!(a.buy_now <= max_price, E_PRICE_CHANGED);
        if (a.bid > 0) aptos_account::transfer(&house::escrow_signer(auction), a.bidder, a.bid);
        let (royalty_payee, royalty, fee) = house::pay(
            buyer, object::address_to_object<Token>(token), seller, a.buy_now, a.fee_bps);
        house::close(auction, who);
        event::emit(AuctionSettled {
            auction, token, seller, winner: who, price: a.buy_now, royalty_payee, royalty, fee,
            bought_now: true,
        });
        let Auction { .. } = a;
    }

    #[test_only]
    /// (quante puntate mancate, motivo e minimo dell'ultima).
    public fun missed_events(): (u64, u8, u128) {
        let v = event::emitted_events<BidMissed>();
        if (v.length() == 0) return (0, 0, 0);
        let e = &v[v.length() - 1];
        (v.length(), e.reason, e.min_bid)
    }

    #[test_only]
    public fun last_auction(): address {
        let v = event::emitted_events<AuctionCreated>();
        v[v.length() - 1].auction
    }

    #[test_only]
    /// (ultimo rimborsato, rimborso, fine) dell'ultima puntata.
    public fun last_bid_event(): (address, u64, u64) {
        let v = event::emitted_events<BidPlaced>();
        let e = &v[v.length() - 1];
        (e.refunded, e.refund, e.end)
    }

    // ---------- letture ----------

    #[view]
    public fun is_auction(auction: address): bool { exists<Auction>(auction) }

    #[view]
    /// (token, venditore, riserva, rilancio minimo, inizio, fine, compra subito).
    public fun auction_info(auction: address): (address, address, u64, u64, u64, u64, u64) acquires Auction {
        assert!(exists<Auction>(auction), E_NO_AUCTION);
        let (token, seller) = house::escrow_info(auction);
        let a = borrow_global<Auction>(auction);
        (token, seller, a.reserve, a.min_increment, a.start, a.end, a.buy_now)
    }

    #[view]
    /// Commissione della Casa annotata nell'asta (quella che si pagherà alla chiusura).
    public fun auction_fee(auction: address): u64 acquires Auction {
        assert!(exists<Auction>(auction), E_NO_AUCTION);
        borrow_global<Auction>(auction).fee_bps
    }

    #[view]
    /// (chi ha la puntata più alta, puntata); (0x0, 0) = nessuna puntata.
    public fun top_bid(auction: address): (address, u64) acquires Auction {
        assert!(exists<Auction>(auction), E_NO_AUCTION);
        let a = borrow_global<Auction>(auction);
        (a.bidder, a.bid)
    }

    #[view]
    /// Puntata minima accettata adesso.
    public fun min_bid(auction: address): u128 acquires Auction {
        assert!(exists<Auction>(auction), E_NO_AUCTION);
        let a = borrow_global<Auction>(auction);
        if (a.bid == 0) (a.reserve as u128) else (a.bid as u128) + (a.min_increment as u128)
    }

    #[view]
    /// Le ultime puntate entrate, dalla più vecchia: (chi, quanto, quando in secondi).
    public fun recent_bids(auction: address): (vector<address>, vector<u64>, vector<u64>) acquires Auction {
        assert!(exists<Auction>(auction), E_NO_AUCTION);
        let a = borrow_global<Auction>(auction);
        let (who, amount, time) = (vector[], vector[], vector[]);
        a.recent.for_each_ref(|b| {
            let b: &BidLog = b;
            who.push_back(b.bidder);
            amount.push_back(b.amount);
            time.push_back(b.time);
        });
        (who, amount, time)
    }

    #[view]
    /// (finestra di prolungamento in secondi, fine massima). Finestra 0 = fine fissa.
    public fun extension_info(auction: address): (u64, u64) acquires Auction {
        assert!(exists<Auction>(auction), E_NO_AUCTION);
        let a = borrow_global<Auction>(auction);
        (a.extension, a.max_end)
    }
}
