using System;
using System.ComponentModel;
using System.IO;

namespace PhotoSelect.Win7
{
    public sealed class PhotoItem : INotifyPropertyChanged
    {
        private bool keep;
        private int rating;
        private bool reviewed;

        public PhotoItem(FileInfo file)
        {
            Path = file.FullName;
            Name = file.Name;
            Length = file.Length;
            WrittenUtcTicks = file.LastWriteTimeUtc.Ticks;
            CreatedUtcTicks = file.CreationTimeUtc.Ticks;
        }

        public event PropertyChangedEventHandler PropertyChanged;

        public string Path { get; private set; }
        public string Name { get; private set; }
        public long Length { get; private set; }
        public long WrittenUtcTicks { get; private set; }
        public long CreatedUtcTicks { get; private set; }

        public bool Keep
        {
            get { return keep; }
            set
            {
                if (keep == value) return;
                keep = value;
                Changed(nameof(Keep));
                Changed(nameof(Status));
            }
        }

        public int Rating
        {
            get { return rating; }
            set
            {
                var next = Math.Max(0, Math.Min(5, value));
                if (rating == next) return;
                rating = next;
                Changed(nameof(Rating));
                Changed(nameof(Stars));
                Changed(nameof(Status));
            }
        }

        public bool Reviewed
        {
            get { return reviewed; }
            set
            {
                if (reviewed == value) return;
                reviewed = value;
                Changed(nameof(Reviewed));
                Changed(nameof(Status));
            }
        }

        public string Stars { get { return Rating == 0 ? "" : new string('★', Rating); } }

        public string Status
        {
            get
            {
                return (Keep ? "✓ " : "") + (Reviewed ? "" : "• ") + Stars;
            }
        }

        public string SizeText
        {
            get
            {
                if (Length < 1000) return Length.ToString("N0") + " байт";
                if (Length < 1000000) return (Length / 1000d).ToString("0.##") + " КБ";
                if (Length < 1000000000) return (Length / 1000000d).ToString("0.##") + " МБ";
                return (Length / 1000000000d).ToString("0.##") + " ГБ";
            }
        }

        public bool IsUnchanged()
        {
            var file = new FileInfo(Path);
            return file.Exists &&
                   file.Length == Length &&
                   file.LastWriteTimeUtc.Ticks == WrittenUtcTicks &&
                   file.CreationTimeUtc.Ticks == CreatedUtcTicks;
        }

        private void Changed(string property)
        {
            var handler = PropertyChanged;
            if (handler != null) handler(this, new PropertyChangedEventArgs(property));
        }
    }
}
