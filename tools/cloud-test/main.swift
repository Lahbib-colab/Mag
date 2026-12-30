import Foundation

// Vecteur produit avec WebCrypto (éditeur web) : l'app doit le relire.
var failures = 0
func check(_ ok: Bool, _ name: String) { print((ok ? "OK   " : "ÉCHEC ") + name); if !ok { failures += 1 } }
let key = CloudCrypto.key(passphrase: "phrase de test Metifab é", salt: Data("0123456789abcdef".utf8))!
let plain = CloudCrypto.open(iv: "YWJjZGVmZ2hpamts", data: "ytwNGj0/mmLOrSkn1QxlpbcCkmvXoA8/ZBORi3UE", key: key)
check(plain == Data("{\"essai\":true}".utf8), "chiffré par le navigateur, relu par l'app")
let box = try! CloudCrypto.seal(Data("retour".utf8), key: key)
check(CloudCrypto.open(iv: box.iv, data: box.data, key: key) == Data("retour".utf8), "aller-retour")
let other = CloudCrypto.key(passphrase: "mauvaise phrase!", salt: Data("0123456789abcdef".utf8))!
check(CloudCrypto.open(iv: box.iv, data: box.data, key: other) == nil, "mauvaise phrase refusée")
exit(failures == 0 ? 0 : 1)
