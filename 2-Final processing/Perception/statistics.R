# ==============================================================================
# RELIEF study
# Florent Moissenet
# Geneva University Hospitals
# 2026
# ==============================================================================
# Planned analyses of perceived assistance and discomfort (H1-H3)
# ==============================================================================

# Folder that contains Data_clean_assistance.csv and Data_clean_discomfort.csv
# (Zenodo dataset, https://doi.org/10.5281/zenodo.24055141). By default, the
# environment variable STIM_DATA_DIR, otherwise the current working directory.
data_dir <- Sys.getenv("STIM_DATA_DIR", unset = ".")
optimised <- c("Min_fatigue", "Min_force", "Min_stress", "Min_pw")
conditions <- c("Rehab", optimised)

read_scores <- function(filename) {
  data <- read.csv(
    file.path(data_dir, filename),
    fileEncoding = "UTF-8-BOM",
    colClasses = c(Participant = "character", Condition = "character")
  )
  required <- c("Participant", "Condition", "Trial", "Value")
  if (!all(required %in% names(data))) {
    stop(filename, ": required columns are ", paste(required, collapse = ", "))
  }
  if (nrow(data) == 0L || anyNA(data[c("Participant", "Condition")]) ||
      any(!nzchar(trimws(data$Participant)))) {
    stop(filename, ": missing participant or condition identifiers")
  }
  participants <- sort(unique(data$Participant))
  rows <- expand.grid(
    Participant = participants, Condition = conditions,
    stringsAsFactors = FALSE
  )
  for (trial in 1:3) {
    rows[[paste0("Trial_", trial)]] <- NA_real_
  }
  rows$Median <- NA_real_
  for (i in seq_len(nrow(rows))) {
    cell <- data[data$Participant == rows$Participant[i] &
                   data$Condition == rows$Condition[i], ]
    if (nrow(cell) != 3L || !setequal(cell$Trial, 1:3) ||
        !is.numeric(cell$Value) || any(!is.finite(cell$Value))) {
      stop(filename, ": expected three finite scores for trials 1, 2 and 3 for ",
           rows$Participant[i], " / ", rows$Condition[i])
    }
    rows[i, paste0("Trial_", 1:3)] <- as.list(cell$Value[match(1:3, cell$Trial)])
    rows$Median[i] <- median(cell$Value)
  }
  rows[order(rows$Participant, match(rows$Condition, conditions)), ]
}

median_table <- function(scores) {
  result <- data.frame(Participant = unique(scores$Participant))
  for (condition in conditions) {
    cell <- scores[scores$Condition == condition, ]
    result[[condition]] <- cell$Median[match(result$Participant, cell$Participant)]
  }
  result
}

paired_wilcoxon <- function(hypothesis, outcome, contrast, x, y, alternative) {
  n_nonzero <- sum(x != y)
  # All-zero differences provide no evidence for the directional alternative.
  statistic <- 0
  p <- 1
  if (n_nonzero > 0L) {
    # Normal approximation with continuity correction handles tied ranks and zeros.
    test <- wilcox.test(x, y, paired = TRUE, alternative = alternative,
                        exact = FALSE, correct = TRUE)
    statistic <- unname(test$statistic)
    p <- test$p.value
  }
  data.frame(Hypothesis = hypothesis, Outcome = outcome, Contrast = contrast,
             Alternative = alternative, N_paired = length(x),
             N_nonzero = n_nonzero, V = statistic, P_raw = p)
}

rehab_contrast <- function(medians) {
  data.frame(
    medians,
    Optimised_mean = rowMeans(medians[optimised]),
    Rehab_minus_Optimised = medians$Rehab - rowMeans(medians[optimised])
  )
}

assistance_trials <- read_scores("Data_clean_assistance.csv")
discomfort_trials <- read_scores("Data_clean_discomfort.csv")
h1_individual <- rehab_contrast(median_table(assistance_trials))
h2_individual <- rehab_contrast(median_table(discomfort_trials))

h1_test <- paired_wilcoxon(
  "H1", "Assistance", "Rehab - Optimised",
  h1_individual$Rehab, h1_individual$Optimised_mean, "greater"
)
h2_test <- paired_wilcoxon(
  "H2", "Discomfort", "Rehab - Optimised",
  h2_individual$Rehab, h2_individual$Optimised_mean, "less"
)

h3_trials <- discomfort_trials[discomfort_trials$Condition %in% optimised, ]
h3_individual <- h2_individual[c("Participant", optimised)]
comparators <- setdiff(optimised, "Min_fatigue")
h3_tests <- vector("list", length(comparators))
for (i in seq_along(comparators)) {
  comparator <- comparators[i]
  h3_individual[[paste0("Min_fatigue_minus_", comparator)]] <-
    h3_individual$Min_fatigue - h3_individual[[comparator]]
  h3_tests[[i]] <- paired_wilcoxon(
    "H3", "Discomfort", paste("Min_fatigue -", comparator),
    h3_individual$Min_fatigue, h3_individual[[comparator]], "greater"
  )
}
h3_tests <- do.call(rbind, h3_tests)
group_tests <- rbind(h1_test, h2_test, h3_tests)
group_tests$P_Holm <- c(NA_real_, NA_real_, p.adjust(h3_tests$P_raw, method = "holm"))

# Descriptive direction counts for the same five planned contrasts.
differences <- c(
  list(h1_individual$Rehab_minus_Optimised, h2_individual$Rehab_minus_Optimised),
  as.list(h3_individual[paste0("Min_fatigue_minus_", comparators)])
)
direction_counts <- group_tests[c("Hypothesis", "Outcome", "Contrast", "N_paired")]
expected_sign <- ifelse(group_tests$Alternative == "less", -1, 1)
for (i in seq_along(differences)) {
  differences[[i]] <- expected_sign[i] * differences[[i]]
}
direction_counts$Expected <- vapply(differences, function(x) sum(x > 0), integer(1))
direction_counts$Tied <- vapply(differences, function(x) sum(x == 0), integer(1))
direction_counts$Opposite <- vapply(differences, function(x) sum(x < 0), integer(1))

# Higher discomfort ranks first. Use average ranks for tied scores.
scores <- as.matrix(h3_individual[optimised])
ranks <- t(apply(scores, 1, function(x) rank(-x, ties.method = "average")))
top_count <- rowSums(scores == scores[, "Min_fatigue"])
at_top <- ranks[, "Min_fatigue"] == (1 + top_count) / 2
h3_ranking <- data.frame(
  Participant = h3_individual$Participant, ranks,
  Min_fatigue_position = ifelse(at_top,
                                ifelse(top_count == 1, "First alone", "Tied first"),
                                "Below first")
)
h3_rank_summary <- as.data.frame(table(factor(
  h3_ranking$Min_fatigue_position,
  levels = c("First alone", "Tied first", "Below first")
)), responseName = "N")
names(h3_rank_summary)[1] <- "Min_fatigue_position"

# The tie-corrected Friedman statistic equals N * (K - 1) * Kendall's W.
n <- nrow(scores)
k <- ncol(scores)
w <- p_exploratory <- NA_real_
if (n > 1L && any(ranks != (k + 1) / 2)) {
  friedman <- friedman.test(scores)
  w <- unname(friedman$statistic) / (n * (k - 1))
  p_exploratory <- friedman$p.value
}
h3_concordance <- data.frame(
  N_participants = n, N_patterns = k, Kendall_W = w,
  P_exploratory = p_exploratory
)

results <- list(
  Group_tests = group_tests,
  H1_assistance_trials_and_medians = assistance_trials,
  H1_assistance_individual = h1_individual,
  H2_discomfort_trials_and_medians = discomfort_trials,
  H2_discomfort_individual = h2_individual,
  H3_discomfort_trials_and_medians = h3_trials,
  H3_discomfort_individual = h3_individual,
  Direction_counts = direction_counts,
  H3_discomfort_ranks = h3_ranking,
  H3_Min_fatigue_rank_summary = h3_rank_summary,
  H3_discomfort_concordance = h3_concordance
)

for (table_name in names(results)) {
  cat("\n", table_name, "\n", sep = "")
  print(results[[table_name]], row.names = FALSE)
}

# Figure
effects <- rbind(
  h1_individual$Rehab_minus_Optimised,
  h2_individual$Rehab_minus_Optimised,
  t(as.matrix(h3_individual[paste0("Min_fatigue_minus_", comparators)]))
)
participants <- h1_individual$Participant
stopifnot(identical(participants, h2_individual$Participant))
labels <- c("H1  Rehab - Optimised", "H2  Rehab - Optimised",
            paste("H3  Min fatigue -", c("Min force", "Min stress", "Min PW")))
y <- c(5.5, 3.8, 2.8, 1.8, 0.8)
n <- length(participants)
limit <- max(1, ceiling(max(abs(effects))))
# Use the reference figure's line colours as endpoints of signed scales.
assistance <- colorRampPalette(c("#244C95", "#FFFFFF", "#C82026"))(201)
discomfort <- colorRampPalette(c("#007D68", "#FFFFFF", "#C82026"))(201)

draw_figure <- function() {
  par(mar = c(4.8, 1, 1, 1), xpd = NA, family = "sans")
  plot.new()
  plot.window(xlim = c(-4.6, n + 4.6), ylim = c(-0.2, 7.1), xaxs = "i", yaxs = "i")
  text(1:n, 6.75, participants, cex = 0.8, font = 2)
  text(n + 1.55, 6.75, "Expected / tie / opposite", cex = 0.72, font = 2)
  text(n + 3.95, 6.75, "One-sided p", cex = 0.72, font = 2)
  text(-4.45, 6.2, "Perceived assistance", adj = 0, font = 2)
  text(-4.45, 4.5, "Perceived discomfort", adj = 0, font = 2)
  p_labels <- c(sprintf("%.4f", group_tests$P_raw[1:2]),
                sprintf("%.3f (Holm)", group_tests$P_Holm[3:5]))
  for (i in seq_along(y)) {
    palette <- if (i == 1) assistance else discomfort
    index <- 101L + round(100 * effects[i, ] / limit)
    rect(seq_len(n) - 0.48, y[i] - 0.43, seq_len(n) + 0.48, y[i] + 0.43,
         col = palette[index], border = "#DFDBD5")
    fills <- col2rgb(palette[index]) / 255
    linear <- ifelse(fills <= 0.04045, fills / 12.92,
                     ((fills + 0.055) / 1.055)^2.4)
    luminance <- drop(c(0.2126, 0.7152, 0.0722) %*% linear)
    text(seq_len(n), y[i], sprintf("%+.2f", effects[i, ]), cex = 0.71,
         col = ifelse(luminance < 0.179, "white", "black"))
    text(-4.45, y[i], labels[i], adj = 0, cex = 0.82)
    text(n + 1.55, y[i],
         sprintf("%d / %d / %d", direction_counts$Expected[i],
                 direction_counts$Tied[i], direction_counts$Opposite[i]), cex = 0.8)
    text(n + 3.95, y[i], p_labels[i], cex = 0.76)
  }
  for (i in 1:2) {
    left <- c(-4.45, 1.2)[i]
    edges <- seq(left, left + 3.4, length.out = 202)
    rect(head(edges, -1), -0.27, tail(edges, -1), -0.05,
         col = list(assistance, discomfort)[[i]], border = NA)
    text(left + c(0, 1.7, 3.4), -0.52, c(-limit, 0, limit), cex = 0.68)
    text(left + 1.7, -0.82, c("Less / more assistance", "Less / more discomfort")[i],
         cex = 0.68)
  }
  text(-4.45, -1.22, "Optimised = participant mean of the four optimised-pattern medians.",
       adj = 0, cex = 0.72)
  text(-4.45, -1.56, sprintf("Min fatigue ranked first alone for %d of %d participants.",
                             h3_rank_summary$N[1], n), adj = 0, cex = 0.72)
}

pdf("Figure3_perceptual_contrasts.pdf", width = 13, height = 5.8)
draw_figure()
invisible(dev.off())
png("Figure3_perceptual_contrasts.png", width = 13, height = 5.8, units = "in", res = 300)
draw_figure()
invisible(dev.off())