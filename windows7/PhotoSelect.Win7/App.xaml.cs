using System;
using System.Windows;

namespace PhotoSelect.Win7
{
    public sealed class App : Application
    {
        [STAThread]
        public static void Main()
        {
            new App().Run(new MainWindow());
        }
    }
}
