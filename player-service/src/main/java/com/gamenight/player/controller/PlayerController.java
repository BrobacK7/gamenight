package com.gamenight.player.controller;

import com.gamenight.player.model.Player;
import com.gamenight.player.repository.PlayerRepository;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.*;

import java.util.List;

@RestController
@RequestMapping("/players")
public class PlayerController {

    private final PlayerRepository playerRepository;

    public PlayerController(PlayerRepository playerRepository) {
        this.playerRepository = playerRepository;
    }

    @PostMapping
    public ResponseEntity<Player> registerPlayer(@RequestBody Player player) {
        Player saved = playerRepository.save(player);
        return ResponseEntity.status(HttpStatus.CREATED).body(saved);
    }

    @GetMapping("/party/{partyId}")
    public ResponseEntity<List<Player>> getPlayersByParty(@PathVariable Long partyId) {
        return ResponseEntity.ok(playerRepository.findByPartyId(partyId));
    }
}
