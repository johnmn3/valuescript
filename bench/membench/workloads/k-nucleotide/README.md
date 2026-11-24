# k-nucleotide — Track 1 (rules-faithful)

Benchmarks Game task, re-derived from the published spec: read
FASTA, take the section whose description begins `>THREE`,
uppercase its sequence. Print the frequency tables of all length-1
and length-2 frames — each line `FRAME COUNT PCT` (PCT =
count/total·100, 3 decimals) — then the counts of five specific
frames as `COUNT\tFRAME`.

## Row rules

- [x] **Sort: count descending, ties by frame ascending**
      (lexicographic). The published game text does not fix a tie
      order; this row fixes it so every port agrees byte for byte.
- [x] Total per table = sequence length − k + 1
- [x] Percentages at exactly 3 decimals (C `%.3f` is the reference;
      Java `%.3f`, Node `toFixed`, and the VS port's manual
      round-to-thousandths formatter all agree with it on the
      verification input — boundary behaviour noted, no divergence
      observed)
- [x] Specific frames: GGT, GGTA, GGTATT, GGTATTTTAATT,
      GGTATTTTAATTTATAGT

## Ports

All `rules-faithful`. VS reads the input file by argv path (same
vehicle note as reverse-complement); all others read stdin.

## Verification (sha256 of stdout)

| input                             | result                                                                                        |
| --------------------------------- | --------------------------------------------------------------------------------------------- |
| fasta n=1000 output (`62d1e8d0…`) | **all 8 cells identical:** `8dbe463363a9fb737ae3ed05bd3c29e9a4bfd0da45d6053ca5edc8a079a08b3e` |
