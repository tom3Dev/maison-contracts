/// Maison.apt, mercato: ASTA IN DIRETTA. Un'asta breve, pensata per un evento dal vivo.
///
/// È un'asta di maison_market::auction (stesso deposito, stessi rimborsi immediati; per puntare,
/// chiudere e annullare si usano auction::bid, auction::settle, auction::cancel) con in più:
/// - durata anche molto breve (da 30 secondi a 24 ore);
/// - prolungamento scelto dal venditore, con gli stessi limiti dell'asta a tempo (finestra da 0
///   a 1 ora e mai più lunga dell'asta, somma dei prolungamenti al più 24 ore);
/// - "compra subito" facoltativo: chi paga quel prezzo chiude l'asta all'istante.
module maison_market::live {
    use aptos_framework::object::Object;
    use aptos_framework::timestamp;
    use aptos_token_objects::token::Token;
    use maison_market::auction;

    /// Inizio o durata non validi.
    const E_BAD_TIME: u64 = 1;
    // (2 non usato: i limiti del prolungamento sono in auction, errore 14)
    /// Il "compra subito" deve stare sopra il prezzo di riserva.
    const E_BAD_BUY_NOW: u64 = 3;

    const MIN_DURATION: u64 = 30;               // 30 secondi
    const MAX_DURATION: u64 = 86400;            // 24 ore
    const MAX_START_DELAY: u64 = 7 * 86400;     // l'inizio al più fra 7 giorni

    /// Crea un'asta in diretta. `start` = 0 (o nel passato) per iniziare subito; `duration` in
    /// secondi (da 30 a 86400); `extension` = finestra di prolungamento (0 = nessuno);
    /// `max_extra` = tetto alla somma dei prolungamenti (limiti in auction::open);
    /// `buy_now` = 0 per non averlo, altrimenti sopra `reserve`; `max_fee_bps`: la commissione
    /// della Casa che il venditore ha visto (se è stata alzata, la creazione fallisce).
    public entry fun create(
        seller: &signer, token: Object<Token>, reserve: u64, min_increment: u64,
        start: u64, duration: u64, extension: u64, max_extra: u64, buy_now: u64, max_fee_bps: u64,
    ) {
        let now = timestamp::now_seconds();
        if (start < now) start = now;
        assert!(start - now <= MAX_START_DELAY, E_BAD_TIME);
        assert!(duration >= MIN_DURATION && duration <= MAX_DURATION, E_BAD_TIME);
        assert!(buy_now == 0 || buy_now > reserve, E_BAD_BUY_NOW);
        auction::open(seller, token, reserve, min_increment, start, start + duration, extension, max_extra, buy_now,
            max_fee_bps);
    }

    /// Compra subito al prezzo fissato dal venditore. `max_price`: il massimo che chi compra
    /// accetta di pagare (di solito il prezzo visto). Vale ad asta in corso, anche in pausa; chi
    /// aveva la puntata più alta è rimborsato nella stessa transazione. Lo stesso effetto si
    /// ottiene con auction::bid e una puntata che raggiunge quel prezzo.
    public entry fun buy_now(buyer: &signer, auction: address, max_price: u64) {
        auction::buy_now(buyer, auction, max_price);
    }
}
