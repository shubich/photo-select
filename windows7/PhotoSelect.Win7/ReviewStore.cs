using System;
using System.Collections.Generic;
using System.IO;
using System.Security.Cryptography;
using System.Text;

namespace PhotoSelect.Win7
{
    public sealed class ReviewStore
    {
        private readonly string file;
        private readonly Dictionary<string, Mark> marks = new Dictionary<string, Mark>(StringComparer.OrdinalIgnoreCase);

        public ReviewStore(string folder)
        {
            var root = Path.Combine(
                Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "PhotoSelectWin7"),
                "Reviews");
            Directory.CreateDirectory(root);
            file = Path.Combine(root, Hash(folder) + ".tsv");
            Load();
        }

        public void Apply(PhotoItem item)
        {
            Mark mark;
            if (!marks.TryGetValue(item.Path, out mark)) return;
            if (mark.Length != item.Length || mark.WrittenUtcTicks != item.WrittenUtcTicks ||
                mark.CreatedUtcTicks != item.CreatedUtcTicks) return;
            item.Keep = mark.Keep;
            item.Rating = mark.Rating;
            item.Reviewed = mark.Reviewed;
        }

        public void Save(IEnumerable<PhotoItem> items)
        {
            using (var output = new StreamWriter(file, false, Encoding.UTF8))
            {
                foreach (var item in items)
                {
                    output.Write(Uri.EscapeDataString(item.Path));
                    output.Write('\t');
                    output.Write(item.Length);
                    output.Write('\t');
                    output.Write(item.WrittenUtcTicks);
                    output.Write('\t');
                    output.Write(item.CreatedUtcTicks);
                    output.Write('\t');
                    output.Write(item.Keep ? "1" : "0");
                    output.Write('\t');
                    output.Write(item.Rating);
                    output.Write('\t');
                    output.WriteLine(item.Reviewed ? "1" : "0");
                }
            }
        }

        private void Load()
        {
            if (!File.Exists(file)) return;
            foreach (var line in File.ReadAllLines(file, Encoding.UTF8))
            {
                var parts = line.Split('\t');
                if (parts.Length != 7) continue;
                long length;
                long written;
                long created;
                int rating;
                if (!long.TryParse(parts[1], out length) ||
                    !long.TryParse(parts[2], out written) ||
                    !long.TryParse(parts[3], out created) ||
                    !int.TryParse(parts[5], out rating)) continue;
                marks[Uri.UnescapeDataString(parts[0])] = new Mark
                {
                    Length = length,
                    WrittenUtcTicks = written,
                    CreatedUtcTicks = created,
                    Keep = parts[4] == "1",
                    Rating = Math.Max(0, Math.Min(5, rating)),
                    Reviewed = parts[6] == "1"
                };
            }
        }

        private static string Hash(string value)
        {
            using (var sha = SHA256.Create())
            {
                var bytes = sha.ComputeHash(Encoding.UTF8.GetBytes(value.ToLowerInvariant()));
                var builder = new StringBuilder(bytes.Length * 2);
                foreach (var item in bytes) builder.Append(item.ToString("x2"));
                return builder.ToString();
            }
        }

        private struct Mark
        {
            public long Length;
            public long WrittenUtcTicks;
            public long CreatedUtcTicks;
            public bool Keep;
            public int Rating;
            public bool Reviewed;
        }
    }
}
