package com.gamenight.stats.controller;

import com.gamenight.stats.dto.PartyStats;
import com.gamenight.stats.service.StatsService;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.*;

@RestController
@RequestMapping("/stats")
public class StatsController {

    private final StatsService statsService;

    public StatsController(StatsService statsService) {
        this.statsService = statsService;
    }

    @GetMapping("/{partyId}")
    public ResponseEntity<PartyStats> getStats(@PathVariable Long partyId) {
        return ResponseEntity.ok(statsService.getStats(partyId));
    }
}
