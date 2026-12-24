{ lib, rustPlatform, pkg-config, sqlite }:

rustPlatform.buildRustPackage {
  pname = "phone-hub-ringer";
  version = "0.1.0";

  src = lib.cleanSource ./ringer;
  cargoLock.lockFile = ./ringer/Cargo.lock;

  nativeBuildInputs = [ pkg-config ];
  buildInputs = [ sqlite ];

  meta.mainProgram = "phone-hub-ringer";
}
