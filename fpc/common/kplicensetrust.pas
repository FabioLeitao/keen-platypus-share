unit kplicensetrust;

{$mode objfpc}{$H+}

{ Embedded golden public trust anchor (#222). Same bytes as
  go/kp-license-check/trust/. Public keys only. }

interface

function EmbeddedLicenseTrustReady: Boolean;
function EmbeddedEd25519OpenSSH: string;
function EmbeddedMLDSAPubPEM: string;

implementation

uses
  SysUtils;

function EmbeddedEd25519OpenSSH: string;
begin
  Result := 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIK5O9TlMhe/F08L8sLfvRy6+6HWP8KLxe+zVILmafoKP data-boar-license-signing-v1';
end;

function EmbeddedMLDSAPubPEM: string;
begin
  Result :=
    '-----BEGIN ML-DSA-65 PUBLIC KEY-----' + LineEnding +
    'k86faSCIzP5GMUmWlcvFQebTNlUZeQVzGwPPLJiQfNC9Xgc/aBGrZsyorgN5jP1k' + LineEnding +
    'JEfmWsazHBafmi41DybYFxbqVni1OcGD9i/IGu/9IDOVI1eBqu+qczxViajNAojD' + LineEnding +
    '+X1ryE7v1nVjfiwMayCNAxfKBnFJWDs6VuDvD3aTVAXVNKO6f5+LGFh4YPYsGq3M' + LineEnding +
    '7zw0PYUTV9MMrg9ggTVhoQ231Ky4rAjubvX+6xzgVnz4n7zH2etpHy1+IU9IKyWV' + LineEnding +
    '2wzmhuWNPLPc3vkEseH20UeGJGeCfByXDzCN69WQuxEieB/tGTa339k9myBJd1jV' + LineEnding +
    'hWUJUNRNa+lMXftzgL3K8U5zMXAxiW46UcKxOv7uPX9si17LHW8FIqk34SZCA79z' + LineEnding +
    'rlzi0I8DtZj46fRG5ftI9t3L+n7gGJ+nVdk6wklAd2czDKVkT694F631b5yn3fK3' + LineEnding +
    'x0D7LkWYBRlxTpOdMPFP5x/WUw+vg07O5VZL9uhoTIJDjyMpYwv3d3ExthJ9VRYg' + LineEnding +
    'Jt85oXJFvZ9zi0seJkRjyFU2breIcrjq4aQupREmkyFVG21N5ZbqcCu7Tm9S1lBP' + LineEnding +
    'BGY/UYtYUZT/2jZchJqvYVUmh7hQ4SM2bGqV3hHTymEwx4YNTUWN0Gtsrg9RLPmu' + LineEnding +
    '/M6sWvBYv6Lg20pmYTFPoHBLGAWCGyz5guIoTQUjD8fxg4f3R/VoTSQa5X3gudLm' + LineEnding +
    'iDXuuzGyayjuSpYdrPYpAlzrhFsoiYh1UD1c9kgFTxHZUEQxH3hZCR4FYHyZRrDG' + LineEnding +
    'N0VEcTyH3O3XygYmsBQuR6lEBHGsK2nZfcoSOohuxWCVpFOKKRNh059wJM0vhA8R' + LineEnding +
    'baT+5Jq5RMah+4vC3PlIhDdEi1Xq85JkmAv8FfWUP0wpv2M+pW2rY5/0KVVeeZNr' + LineEnding +
    'NRPbCq1sUBLU7sVAB/axqBihQIuqKJP+UqpFbNb+N4iv9Kxe4vhMhjGksxodf9Qq' + LineEnding +
    '4DWhST+0A1wJXh3fKAK83RwItMYffThCpDCfJWT+gkVR3G67AmuSWdSo4Q310/bx' + LineEnding +
    '5McBM0pcpFkOHRfO13G+JMmy76vHhuHkvY3UjQBbTao8ZHMqqKf/PDezHOsyc6B5' + LineEnding +
    'PBF7HGvQSLFJhAFCOq5Rf/RdM2Fk/gGkk+Nb5AFYuZO5vyYlOfTTE6/J7nQOhndj' + LineEnding +
    'a1SYzLwTfSvsastGiY4dqPZBSXzSuksczl+de+/G78cLZRffFIfi7tMlGb3diApK' + LineEnding +
    'nDBhupvfQXO98QPned9i/J9uDErgwsozugVRqMOfxlPrBmu0qpGvcAobYIlfJitX' + LineEnding +
    'HXrgKnpwxEg+GcRGCTWnS6vbL302l2hEJqKWxJrL2ZJOWclxOTIM1a9mJh00rh34' + LineEnding +
    'Fu/TDk6FzP3pOKf/IETarPdn2TUfgff9W7B+M2qI5Kj+ujqOtOJ0YSftm3z4keWo' + LineEnding +
    '406eGoKLGv2CACtzegePx5dp5B8hsrKVl+7QG20o9eH9JAtECdbjiVXKtXnItX2K' + LineEnding +
    'oHhHlhabku5LSZnRET1gz+n2F2nSoFy5sCAemB4SHb1hPNt8xrZXa++BYXsg7L5Y' + LineEnding +
    'uUHQ9tUgTaCt0oqyvWvxMWmzAH/7lm8ZjzMK7mct/lRplQ7brgL/ZyEKkruvlX9C' + LineEnding +
    'ydpdPpMEnhLW0q3qw+JB1l3ntfxbZgbhvMDhN9vTTqikGvLXNSiwz8n05FiWyoN5' + LineEnding +
    'MelKBpzm2O2fy3WcbekQJ/u91v/W2u5gu1GI/ayfCi7g/4JFy5RyrxMjQIScc5MY' + LineEnding +
    'UepB/wQpbX3aMztwUsfxVH6Gv+NdV5gC8F29RnfHtAXDLMW2ldfaGOIMdiUbejy2' + LineEnding +
    '53zYNQmevBczoqlC0FlWXtZDFOqT9fZApTl/nmCXkDDRXv3gAKfS2UEl9e8YzEdy' + LineEnding +
    '+1pURzgaOW7mZ5lwoYJUsjLCgoQvJRtwT9yK1bFulv3XteX2IQQkcHxbPtOEpkM/' + LineEnding +
    'fZr4Yl4LK3lSsKY+VzAD3VI8HSGt8KPsD7VUT4BbFVmMs3XEa3/YSaU/0/3VkxjG' + LineEnding +
    '5H6ycklGH43gLiTRQrW3JAJYkJ5mc0HE7XpVR/dnmadtk8QknXoUKsjgpl1qtQJc' + LineEnding +
    'yaqbHFphJXbJVxNJYKivUsnmzfRVR9EpyJz4cE9D94uF4TZCxNHddmHeLEJvQ4aC' + LineEnding +
    '8P1gO0dwtEjnXClQhf0mFv4Q1o45r2W3J1jx6HJkMX7B95eEwgybE4UDIOAekIQS' + LineEnding +
    'mNQNNB9b0Ylvc+BaLOPKOpDIGHD7xF1O5jC8x4+5ISKd75iRNxVZXLuAziatZgt8' + LineEnding +
    'e9Q36jJPOg6ahnKa86b241OObJhJ7LaRC3TX1y7LklAUM78Mb8kQY3kDwAnpRquW' + LineEnding +
    'IUZgjS+js/Atr83d4xdn2Svyh9+svNSFlxoDuqxKT/WHxPKFpXFT6xXF7l+BYyW9' + LineEnding +
    'h3WFzX5ANuDdNFW8RvqCG3gywDx0tR/9KBVDJsdez3ZbNgVa19Gr3cO/KllovoVn' + LineEnding +
    'TIyVATBHc0pWODNnMXCK1HIPuSVXFNOAXl0gJ3hD5hb+6PLpHedbrEQapyVFz+Ie' + LineEnding +
    '6gbKVwmNQco6UP3sA2LxWrPVNZmPhbkMOwEPprB4/7LxrmL+xHsy1IWuzN+xU109' + LineEnding +
    'MjefyJlsiFy84ftXcGjszyoBRmTySO9DtToHGnEvJmM=' + LineEnding +
    '-----END ML-DSA-65 PUBLIC KEY-----';
end;

function EmbeddedLicenseTrustReady: Boolean;
begin
  Result := (Pos('ssh-ed25519 ', EmbeddedEd25519OpenSSH) = 1)
    and (Pos('-----BEGIN ML-DSA-65 PUBLIC KEY-----', EmbeddedMLDSAPubPEM) = 1)
    and (Pos('-----END ML-DSA-65 PUBLIC KEY-----', EmbeddedMLDSAPubPEM) > 1);
end;

end.
