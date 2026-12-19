package com.slyph.cloverreports.database;

import com.slyph.cloverreports.managers.ReportManager;
import org.bukkit.configuration.MemoryConfiguration;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.condition.EnabledIfEnvironmentVariable;
import org.junit.jupiter.api.io.TempDir;

import java.nio.file.Path;
import java.util.UUID;
import java.util.logging.Logger;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertTrue;

/** Uses only the disposable loopback schema created by the CI runner. */
@EnabledIfEnvironmentVariable(named = "CLOVERREPORTS_TEST_MYSQL_PASSWORD", matches = ".+")
final class SharedMySqlIntegrationTest {
    @Test
    void twoPoolsShareReportsAndRespectReviewOwnership(@TempDir Path folder) {
        var config = new MemoryConfiguration();
        config.set("storage.type", "mysql");
        config.set("mysql.host", "127.0.0.1");
        config.set("mysql.database", "cloverreports_ci");
        config.set("mysql.username", "cloverreports_ci");
        config.set("mysql.password", System.getenv("CLOVERREPORTS_TEST_MYSQL_PASSWORD"));
        config.set("mysql.use-ssl", false);
        var logger = Logger.getLogger("SharedMySqlIntegrationTest");
        var firstDb = DatabaseManager.fromConfig(null, config, folder, logger);
        var secondDb = DatabaseManager.fromConfig(null, config, folder, logger);
        try {
            assertTrue(firstDb.connect());
            assertTrue(firstDb.createReportsTable());
            assertTrue(secondDb.connect());
            assertTrue(secondDb.createReportsTable());
            var first = new ReportManager(firstDb, logger);
            var second = new ReportManager(secondDb, logger);
            var reporter = UUID.randomUUID();
            var target = UUID.randomUUID();
            var moderator = UUID.randomUUID();
            String targetName = "T" + target.toString().substring(0, 8);
            var result = first.submitReport(reporter, "Reporter", target, targetName, "spam", "Спам", null);
            assertEquals(ReportManager.SubmissionStatus.SUCCESS, result.getStatus());
            assertEquals(ReportManager.SubmissionStatus.DUPLICATE,
                    second.submitReport(reporter, "Reporter", target, targetName, "spam", "Спам", null).getStatus());
            long id = result.getCaseId();
            var claim = first.claimReview(id, moderator, "Moderator");
            assertTrue(claim.isAcquired());
            assertEquals(ReportManager.ReviewClaimStatus.HELD_BY_OTHER,
                    second.claimReview(id, UUID.randomUUID(), "Other").getStatus());
            assertEquals(ReportManager.ModeratorNoteUpdateResult.SUCCESS,
                    first.updateModeratorNote(id, "Проверено", moderator, "Moderator"));
            assertEquals("Проверено", second.getCase(id).orElseThrow().getNotes().getFirst().getNote());
            assertTrue(first.startPunishment(claim.getLease(), "Спам"));
            second.recoverInterruptedPunishments();
            assertTrue(first.completePunishment(claim.getLease(), "Спам"));
            assertEquals(ReportManager.STATUS_RESOLVED, second.getCase(id).orElseThrow().getStatus());
        } finally {
            secondDb.disconnect();
            firstDb.disconnect();
        }
    }
}
