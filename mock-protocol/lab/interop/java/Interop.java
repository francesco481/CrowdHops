import java.io.ByteArrayOutputStream;
import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.security.KeyFactory;
import java.security.MessageDigest;
import java.security.Signature;
import java.security.spec.EdECPrivateKeySpec;
import java.security.spec.NamedParameterSpec;
import java.security.spec.X509EncodedKeySpec;
import java.util.Arrays;
import java.util.HashMap;
import java.util.HexFormat;
import java.util.Map;
import javax.crypto.AEADBadTagException;
import javax.crypto.Cipher;
import javax.crypto.Mac;
import javax.crypto.spec.GCMParameterSpec;
import javax.crypto.spec.SecretKeySpec;

public class Interop {
    private static final HexFormat HEX = HexFormat.of();
    private final Map<String, String> vectors = new HashMap<>();
    private boolean failed;

    public static void main(String[] args) {
        if (args.length != 2) {
            System.out.println("FAIL input: expected <vectorsPath> <outPath>");
            System.exit(1);
        }
        Interop checker = new Interop();
        if (checker.check("input", () -> checker.load(Path.of(args[0])), false)) {
            checker.run(Path.of(args[1]));
        }
        if (checker.failed) System.exit(1);
    }

    private void load(Path path) throws Exception {
        for (String line : Files.readAllLines(path)) {
            if (line.isBlank() || line.stripLeading().startsWith("#")) continue;
            String[] entry = line.split("=", 2);
            require(entry.length == 2 && !entry[0].isBlank(), "invalid vector line");
            require(vectors.putIfAbsent(entry[0].strip(), entry[1].strip()) == null,
                    "duplicate vector " + entry[0]);
        }
    }

    private String value(String name) {
        String value = vectors.get(name);
        require(value != null, "missing vector " + name);
        return value;
    }

    private byte[] bytes(String name) { return HEX.parseHex(value(name)); }
    private long number(String name, long max) {
        long result = Long.parseLong(value(name));
        require(result >= 0 && result <= max, name + " out of range");
        return result;
    }

    @FunctionalInterface
    private interface Check { void run() throws Exception; }

    private boolean check(String name, Check check, boolean printSuccess) {
        try {
            check.run();
            if (printSuccess) System.out.println("OK " + name);
            return true;
        } catch (Exception e) {
            failed = true;
            String reason = e.getMessage();
            System.out.println("FAIL " + name + ": " +
                    (reason == null ? e.getClass().getSimpleName() : reason));
            return false;
        }
    }

    private void check(String name, Check check) { check(name, check, true); }

    private static void require(boolean condition, String reason) {
        if (!condition) throw new IllegalArgumentException(reason);
    }

    private static void equal(byte[] actual, byte[] expected, String field) {
        require(Arrays.equals(actual, expected), field + " mismatch");
    }

    private static byte[] ascii(String s) { return s.getBytes(StandardCharsets.US_ASCII); }

    private static byte[] join(byte[]... parts) {
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        for (byte[] part : parts) out.writeBytes(part);
        return out.toByteArray();
    }

    private static byte[] read(ByteBuffer in, int n) {
        require(n <= in.remaining(), "truncated field");
        byte[] result = new byte[n];
        in.get(result);
        return result;
    }

    private static int u8(ByteBuffer in) { return Byte.toUnsignedInt(read(in, 1)[0]); }
    private static int u16(ByteBuffer in) { return (u8(in) << 8) | u8(in); }
    private static long u32(ByteBuffer in) { return ((long) u16(in) << 16) | u16(in); }
    private static byte[] be32(long n) { return ByteBuffer.allocate(4).putInt((int) n).array(); }
    private static void end(ByteBuffer in) { require(!in.hasRemaining(), "trailing bytes"); }

    private byte[] memberId() throws Exception {
        return Arrays.copyOf(MessageDigest.getInstance("SHA-256")
                .digest(join(ascii("CHv1 member"), bytes("sender_sign_pub"))), 8);
    }

    private static byte[] hmac(byte[] key, byte[] message) throws Exception {
        Mac mac = Mac.getInstance("HmacSHA256");
        mac.init(new SecretKeySpec(key, "HmacSHA256"));
        return mac.doFinal(message);
    }

    private byte[] derivedTag(String label, long day, byte[]... context) throws Exception {
        return Arrays.copyOf(hmac(bytes("epoch_key"),
                join(ascii(label), join(context), be32(day))), 8);
    }

    private byte[] crypt(int mode, byte[] id, byte[] header, byte[] payload) throws Exception {
        // HKDF extract followed by the single expand block needed for 32 bytes.
        byte[] prk = hmac(id, bytes("epoch_key"));
        byte[] key = hmac(prk, join(ascii("CHv1 evt"), new byte[]{1}));
        Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
        cipher.init(mode, new SecretKeySpec(key, "AES"), new GCMParameterSpec(128, new byte[12]));
        cipher.updateAAD(header);
        return cipher.doFinal(payload);
    }

    private record Envelope(int type, byte[] id, byte[] gtag, long created, int ttl,
                            byte[] slot, long seq, byte[] header, byte[] ct) {}

    private static Envelope parse(byte[] packet) {
        ByteBuffer in = ByteBuffer.wrap(packet);
        require(u8(in) == 1, "invalid envelope version");
        int type = u8(in);
        require(type == 1 || type == 2, "invalid envelope type");
        int flags = u8(in);
        require(flags == (type == 2 ? 1 : 0), "invalid envelope flags");
        byte[] id = read(in, 16);
        byte[] gtag = read(in, 8);
        long created = u32(in);
        int ttl = u16(in);
        byte[] slot = flags == 1 ? read(in, 8) : new byte[0];
        long seq = flags == 1 ? u32(in) : 0;
        int length = u16(in);
        require(length >= 88, "ciphertext too short");
        byte[] header = Arrays.copyOf(packet, in.position());
        byte[] ct = read(in, length);
        end(in);
        return new Envelope(type, id, gtag, created, ttl, slot, seq, header, ct);
    }

    private byte[] open(Envelope envelope) throws Exception {
        ByteBuffer plain = ByteBuffer.wrap(crypt(Cipher.DECRYPT_MODE,
                envelope.id(), envelope.header(), envelope.ct()));
        byte[] member = read(plain, 8);
        byte[] signature = read(plain, 64);
        byte[] body = read(plain, plain.remaining());
        equal(member, bytes("sender_member_id"), "plaintext member ID");
        Signature verifier = Signature.getInstance("Ed25519");
        byte[] encoded = join(HEX.parseHex("302a300506032b6570032100"), bytes("sender_sign_pub"));
        verifier.initVerify(KeyFactory.getInstance("Ed25519").generatePublic(new X509EncodedKeySpec(encoded)));
        verifier.update(join(ascii("CHv1 sig"), envelope.header(), member, body));
        require(verifier.verify(signature), "invalid signature");
        return body;
    }

    private byte[] seal() throws Exception {
        byte[] id = bytes("seal_id");
        byte[] body = bytes("seal_text_utf8");
        long created = number("seal_created", 0xffffffffL);
        int ttl = (int) number("seal_ttl_min", 0xffff);
        require(id.length == 16 && body.length <= 0xffff - 88, "invalid seal ID or body length");
        byte[] header = ByteBuffer.allocate(35).put(new byte[]{1, 1, 0}).put(id)
                .put(derivedTag("CHv1 tag", created / 86400)).putInt((int) created)
                .putShort((short) ttl).putShort((short) (body.length + 88)).array();
        byte[] member = memberId();
        Signature signer = Signature.getInstance("Ed25519");
        signer.initSign(KeyFactory.getInstance("Ed25519").generatePrivate(
                new EdECPrivateKeySpec(NamedParameterSpec.ED25519, bytes("sender_sign_seed"))));
        signer.update(join(ascii("CHv1 sig"), header, member, body));
        return join(header, crypt(Cipher.ENCRYPT_MODE, id, header, join(member, signer.sign(), body)));
    }

    private void dataFrames() {
        byte[] message = bytes("msg_envelope");
        byte[] id = parse(message).id();
        int expectedCount = (message.length + 127) / 128;
        byte[][] chunks = new byte[expectedCount][];
        for (String frame : value("data_frames").split(",", -1)) {
            ByteBuffer in = ByteBuffer.wrap(HEX.parseHex(frame.strip()));
            require(u8(in) == 1 && u8(in) == 4, "invalid DATA prefix");
            equal(read(in, 16), id, "DATA ID");
            int idx = u8(in);
            int count = u8(in);
            u8(in); // hops
            int total = u16(in);
            require(total == message.length && count == expectedCount, "invalid DATA total or count");
            require(idx < count && chunks[idx] == null, "invalid or duplicate DATA index");
            chunks[idx] = read(in, Math.min(128, total - idx * 128));
            end(in);
        }
        for (byte[] chunk : chunks) require(chunk != null, "missing DATA chunk");
        equal(join(chunks), message, "reassembled DATA");
    }

    private static final class Frame {
        private final ByteBuffer input;
        private final ByteArrayOutputStream output = new ByteArrayOutputStream();

        Frame(byte[] packet, int type) {
            input = ByteBuffer.wrap(packet);
            require(number(1) == 1 && number(1) == type, "invalid frame prefix");
        }

        long number(int width) {
            long value = switch (width) {
                case 1 -> u8(input);
                case 2 -> u16(input);
                case 4 -> u32(input);
                default -> throw new IllegalArgumentException("invalid field width");
            };
            for (int shift = (width - 1) * 8; shift >= 0; shift -= 8) {
                output.write((int) (value >>> shift) & 0xff);
            }
            return value;
        }

        String hex(int width) {
            byte[] field = read(input, width);
            output.writeBytes(field);
            return HEX.formatHex(field);
        }

        void verify(byte[] packet) {
            end(input);
            equal(output.toByteArray(), packet, "re-encoded frame");
        }
    }

    private void hello() {
        byte[] packet = bytes("hello_frame");
        Frame frame = new Frame(packet, 1);
        String fields = "verMin=" + frame.number(1) + " verMax=" + frame.number(1)
                + " caps=" + frame.number(2) + " eph=" + frame.hex(8)
                + " mtu=" + frame.number(2) + " kbps=" + frame.number(2)
                + " battery=" + frame.number(1) + " storeFree=" + frame.number(1)
                + " load=" + frame.number(1) + " contacts=" + frame.number(1)
                + " stableS=" + frame.number(2) + " role=" + frame.number(1);
        frame.verify(packet);
        System.out.println("HELLO " + fields);
    }

    private void summary() {
        byte[] packet = bytes("summary_frame");
        Frame frame = new Frame(packet, 2);
        long flags = frame.number(1);
        int nTags = (int) frame.number(1);
        String[] tags = new String[nTags];
        for (int i = 0; i < nTags; i++) tags[i] = frame.hex(8);
        long held = frame.number(4);
        long k = frame.number(1);
        int bloomLen = (int) frame.number(2);
        String bloom = frame.hex(bloomLen);
        int nBuckets = (int) frame.number(1);
        String[] buckets = new String[nBuckets];
        for (int i = 0; i < nBuckets; i++) {
            buckets[i] = "(count=" + frame.number(2) + " fp=" + frame.hex(8) + ")";
        }
        frame.verify(packet);
        System.out.println("SUMMARY flags=" + flags + " nTags=" + nTags + " tags=" + Arrays.toString(tags)
                + " held=" + held + " k=" + k + " bloomLen=" + bloomLen + " bloom=" + bloom
                + " nBuckets=" + nBuckets + " buckets=" + Arrays.toString(buckets));
    }

    private void rejectTamper(boolean header) throws Exception {
        byte[] packet = bytes("msg_envelope");
        parse(packet);
        packet[header ? 20 : packet.length - 1] ^= 1;
        Envelope envelope = parse(packet);
        try {
            crypt(Cipher.DECRYPT_MODE, envelope.id(), envelope.header(), envelope.ct());
        } catch (AEADBadTagException expected) {
            return;
        }
        throw new IllegalArgumentException("AES-GCM accepted modified packet");
    }

    private void run(Path output) {
        check("member_id", () -> equal(memberId(), bytes("sender_member_id"), "member ID"));
        check("gtag", () -> equal(derivedTag("CHv1 tag", number("day", 0xffffffffL)),
                bytes("msg_gtag"), "MSG gtag"));
        check("slot", () -> equal(derivedTag("CHv1 slot", number("pos_created", 0xffffffffL) / 86400,
                memberId()), bytes("pos_slot"), "POS slot"));
        check("msg_envelope", () -> {
            Envelope msg = parse(bytes("msg_envelope"));
            require(msg.type() == 1, "expected MSG");
            equal(open(msg), bytes("msg_text_utf8"), "MSG body");
            equal(msg.gtag(), bytes("msg_gtag"), "MSG gtag");
            equal(msg.id(), bytes("msg_id"), "MSG ID");
            require(msg.created() == number("created", 0xffffffffL)
                    && msg.ttl() == number("msg_ttl_min", 0xffff), "MSG created or TTL mismatch");
        });
        check("pos_envelope", () -> {
            Envelope pos = parse(bytes("pos_envelope"));
            require(pos.type() == 2, "expected POS");
            byte[] body = open(pos);
            require(body.length == 10, "invalid POS body length");
            equal(body, bytes("pos_body"), "POS body");
            equal(pos.slot(), bytes("pos_slot"), "POS slot");
            equal(pos.id(), bytes("pos_id"), "POS ID");
            require(pos.seq() == number("pos_seq", 0xffffffffL), "POS sequence mismatch");
            require(pos.created() == number("pos_created", 0xffffffffL), "POS created mismatch");
            equal(pos.gtag(), derivedTag("CHv1 tag", pos.created() / 86400), "POS gtag");
        });
        check("data_frames", this::dataFrames);
        check("hello_frame", this::hello);
        check("summary_frame", this::summary);
        check("tamper_header", () -> rejectTamper(true));
        check("tamper_ciphertext", () -> rejectTamper(false));
        check("seal_msg", () -> {
            byte[] sealed = seal();
            equal(sealed, bytes("sealed_expected"), "sealed envelope");
            Files.writeString(output, "sealed_envelope=" + HEX.formatHex(sealed) + "\n");
        });
    }
}
