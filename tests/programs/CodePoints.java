public class CodePoints {
    public static void main(String[] args) {
        String text = "a😀é";
        for (int i = 0; i < text.length(); i += Character.charCount(text.codePointAt(i))) System.out.print(Integer.toHexString(text.codePointAt(i)) + " ");
        System.out.println(new String(new int[] { 0x1F600, 'b', 0xE9 }, 0, 2) + Character.toChars(0x1F600).length + (char) Character.toTitleCase('q') + Character.toTitleCase((int) 'z'));
        System.out.println(Character.isLetter((int) 'x') + " " + Character.isSurrogate(text.charAt(1)) + " " + Character.isWhitespace(32) + " " + text.codePointAt(2));
        try { Character.toChars(-1); } catch (IllegalArgumentException e) { System.out.println(e.getMessage()); }
    }
}
