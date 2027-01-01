# Reading every trial on a topic

An experiment, not ready to ship. The phone finds the trials on a topic, a small
model labels what each one found, and the page plots them.

Tested on 200 trials over 10 topics the model never learned from. Two careful
readers labelled them separately and agreed on 181.

| Reader | Labels shown | Right |
|---|---|---|
| Word rules | 96 | 52% |
| Apple's on-device AI | 165 | 51% |
| This model, every answer | 142 | 53% |
| This model, cutoff 0.7 | 49 | 72% |
| This model and word rules agree, cutoff 0.7 | 26 | 85% |

The bar was 95%. Nearly every mistake is a result claimed for a study that never
tested the question against a comparison group. The cutoffs were compared on the
same 200 trials, so expect slightly worse in practice.

The model starts from BiomedBERT (MIT) and learned from Evidence Inference (MIT)
and the `tune-labels` files. It is 105 MB and isn't kept in git.
