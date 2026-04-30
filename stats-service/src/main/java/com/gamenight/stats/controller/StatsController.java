package com.gamenight.stats.controller;

import com.gamenight.stats.client.PartyClient;
import com.gamenight.stats.client.PlayerClient;
import com.gamenight.stats.dto.PartyResponse;
import com.gamenight.stats.dto.PartyStats;
import com.gamenight.stats.dto.PlayerResponse;
import io.github.resilience4j.circuitbreaker.annotation.CircuitBreaker;
import io.github.resilience4j.retry.annotation.Retry;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.*;

import java.util.List;

@RestController
@RequestMapping("/stats")
public class StatsController {

    private static final Logger log = LoggerFactory.getLogger(StatsController.class);

    private final PartyClient partyClient;
    private final PlayerClient playerClient;

    public StatsController(PartyClient partyClient, PlayerClient playerClient) {
        this.partyClient = partyClient;
        this.playerClient = playerClient;
    }

    @GetMapping("/{partyId}")
    public ResponseEntity<PartyStats> getStats(@PathVariable Long partyId) {
        PartyStats stats = buildStats(partyId);
        return ResponseEntity.ok(stats);
    }

    @CircuitBreaker(name = "playerService", fallbackMethod = "fallbackStats")
    @Retry(name = "playerService")
    public PartyStats buildStats(Long partyId) {
        PartyResponse party = partyClient.getPartyById(partyId);
        List<PlayerResponse> players = playerClient.getPlayersByParty(partyId);
        return new PartyStats(party.getName(), party.getGameType(), players.size());
    }

    public PartyStats fallbackStats(Long partyId, Throwable t) {
        log.warn("Fallback triggered for partyId={} : {}", partyId, t.getMessage());
        try {
            PartyResponse party = partyClient.getPartyById(partyId);
            return new PartyStats(party.getName(), party.getGameType(), -1);
        } catch (Exception e) {
            return new PartyStats("Unknown", "Unknown", -1);
        }
    }
}
