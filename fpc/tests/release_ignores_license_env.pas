program release_ignores_license_env;

{$mode objfpc}{$H+}

uses
  cthreads,
  kpremoraclient;

begin
  if LicenseCheckBinOverride <> '' then
    Halt(1);
  if RemoraCheckoutDir = '' then
    Halt(2);
end.
