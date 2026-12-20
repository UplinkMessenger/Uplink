# DeepFilterNet inference library

This directory contains the inference modules and the default DeepFilterNet3
model from Rikorose/DeepFilterNet at 7b14b895fe7fc42cab72b4a4c1e49c982bd6404b.
The upstream license files are included. The model archive SHA-256 is
`c94d91f70911001c946e0fabb4aa9adc37045f45a03b56008cb0c8244cb63616`.

The published crate pins older inference packages. This subset uses Tract
0.22.7 and ndarray 0.16 together. It uses the graph's sym method and ndarray's
explicit reshape API. Only the inference path is built. Keep these sources
together with the model so locked builds work without an extra fetch.
